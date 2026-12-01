// Command builder composes self-hosted runner images from a catalog of tools.
//
//	builder lock     <image-dir>...   resolve versions for new/changed tool specs, write image.lock.json
//	builder upgrade  <image-dir>...   re-resolve every tool to the newest matching version
//	builder check    <image-dir>...   validate image.yaml against the catalog and the lock file
//	builder report   <image-dir>...   write SOFTWARE.md next to image.yaml
//	builder generate <image-dir>      write the Docker build context (Dockerfile + scripts), print content tag
//	builder build    <image-dir>      generate + build (local docker buildx, or ACR Tasks with -acr)
//	builder tools                     list the tool catalog
//
// Common flags: -template <dir> (template repo root, default ".") and -tools <dir,...>
// (extra tool directories that extend/override <template>/tools).
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"

	"github.com/azxmod/gh-runner-aca-jobs/builder/internal/config"
	"github.com/azxmod/gh-runner-aca-jobs/builder/internal/generate"
	"github.com/azxmod/gh-runner-aca-jobs/builder/internal/resolve"
)

type common struct {
	template string
	tools    string
}

func (c *common) register(fs *flag.FlagSet) {
	fs.StringVar(&c.template, "template", envOr("BUILDER_TEMPLATE", "."), "template repository root (contains runner/ and tools/)")
	fs.StringVar(&c.tools, "tools", os.Getenv("BUILDER_TOOLS"), "comma-separated extra tool directories (override the template catalog)")
}

func (c *common) catalog() (config.Catalog, error) {
	dirs := []string{filepath.Join(c.template, "tools")}
	for _, d := range strings.Split(c.tools, ",") {
		if d = strings.TrimSpace(d); d != "" {
			dirs = append(dirs, d)
		}
	}
	return config.LoadCatalog(dirs...)
}

func envOr(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

// version is set at release build time: -ldflags "-X main.version=v1.2.3".
var version = "dev"

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	cmd, args := os.Args[1], os.Args[2:]
	var err error
	switch cmd {
	case "lock":
		err = cmdLock(args, false)
	case "upgrade":
		err = cmdLock(args, true)
	case "check":
		err = cmdCheck(args)
	case "report":
		err = cmdReport(args)
	case "generate":
		err = cmdGenerate(args)
	case "build":
		err = cmdBuild(args)
	case "tools":
		err = cmdTools(args)
	case "version", "-version", "--version":
		fmt.Println("builder", version)
		return
	case "-h", "--help", "help":
		usage()
		return
	default:
		usage()
		err = fmt.Errorf("unknown command %q", cmd)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "error:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprint(os.Stderr, `usage: builder <command> [flags] <image-dir>...

commands:
  lock      resolve versions for new/changed tool specs and write image.lock.json
  upgrade   re-resolve all tools to the newest matching versions (-changes <file> writes a summary)
  check     validate image.yaml against the tool catalog and the lock file
  report    write SOFTWARE.md
  generate  write the Docker build context (-o <dir>) and print its content tag
  build     generate and build (-tag, -push, -acr <registry>)
  tools     list the tool catalog
  version   print the builder version

common flags: -template <dir>  -tools <dir,...>   (env: BUILDER_TEMPLATE, BUILDER_TOOLS)
`)
}

// load reads image + catalog + runner version and validates the image against the catalog.
func load(c *common, dir string) (*config.Image, config.Catalog, string, error) {
	img, err := config.LoadImage(dir)
	if err != nil {
		return nil, nil, "", err
	}
	cat, err := c.catalog()
	if err != nil {
		return nil, nil, "", err
	}
	if err := cat.Validate(img); err != nil {
		return nil, nil, "", err
	}
	_, runner, err := generate.RunnerBase(c.template)
	if err != nil {
		return nil, nil, "", err
	}
	return img, cat, runner, nil
}

func cmdLock(args []string, upgrade bool) error {
	fs := flag.NewFlagSet("lock", flag.ExitOnError)
	var c common
	c.register(fs)
	changesFile := fs.String("changes", "", "write a markdown summary of version changes to this file (upgrade)")
	fs.Parse(args)
	if fs.NArg() == 0 {
		return errors.New("no image directories given")
	}
	ctx := context.Background()
	var changes []string
	for _, dir := range fs.Args() {
		img, cat, runner, err := load(&c, dir)
		if err != nil {
			return err
		}
		old, err := config.LoadLock(dir)
		if err != nil {
			return err
		}
		lock := &config.Lock{Image: img.Name, Runner: runner, Tools: map[string][]config.LockedTool{}}
		if old != nil && old.Runner != runner {
			changes = append(changes, fmt.Sprintf("| %s | runner | %s | %s |", img.Name, old.Runner, runner))
		}
		for _, name := range img.ToolNames() {
			t := cat[name]
			r, err := resolve.Get(t.Resolver)
			if err != nil {
				return fmt.Errorf("tool %s: %w", name, err)
			}
			for i, spec := range cat.Specs(img, name) {
				var prev *config.LockedTool
				if old != nil && i < len(old.Tools[name]) && old.Tools[name][i].Spec == spec {
					prev = &old.Tools[name][i]
				}
				if prev != nil && !upgrade {
					lock.Tools[name] = append(lock.Tools[name], *prev)
					continue
				}
				res, err := r(ctx, spec)
				if err != nil {
					return fmt.Errorf("image %s, tool %s %q: %w", img.Name, name, spec, err)
				}
				lt := config.LockedTool{Spec: spec, Version: res.Version, Vars: res.Vars}
				lock.Tools[name] = append(lock.Tools[name], lt)
				switch {
				case prev == nil:
					fmt.Printf("%s: %s %s -> %s\n", img.Name, name, spec, res.Version)
				case prev.Version != res.Version:
					fmt.Printf("%s: %s %s -> %s (was %s)\n", img.Name, name, spec, res.Version, prev.Version)
					changes = append(changes, fmt.Sprintf("| %s | %s | %s | %s |", img.Name, name, prev.Version, res.Version))
				}
			}
		}
		if err := config.SaveLock(dir, lock); err != nil {
			return err
		}
		if err := writeReport(&c, img, cat, lock); err != nil {
			return err
		}
	}
	if *changesFile != "" {
		body := "No version changes.\n"
		if len(changes) > 0 {
			body = "| Image | Tool | From | To |\n|---|---|---|---|\n" + strings.Join(changes, "\n") + "\n"
		}
		if err := os.WriteFile(*changesFile, []byte(body), 0o644); err != nil {
			return err
		}
	}
	return nil
}

func writeReport(c *common, img *config.Image, cat config.Catalog, lock *config.Lock) error {
	md := generate.Report(generate.Input{TemplateDir: c.template, Image: img, Catalog: cat, Lock: lock})
	return os.WriteFile(filepath.Join(img.Dir, "SOFTWARE.md"), []byte(md), 0o644)
}

func cmdCheck(args []string) error {
	fs := flag.NewFlagSet("check", flag.ExitOnError)
	var c common
	c.register(fs)
	fs.Parse(args)
	if fs.NArg() == 0 {
		return errors.New("no image directories given")
	}
	var errs []error
	for _, dir := range fs.Args() {
		img, cat, runner, err := load(&c, dir)
		if err != nil {
			errs = append(errs, err)
			continue
		}
		lock, err := config.LoadLock(dir)
		if err == nil {
			err = lock.Matches(cat, img, runner)
		}
		if err == nil {
			want := generate.Report(generate.Input{TemplateDir: c.template, Image: img, Catalog: cat, Lock: lock})
			got, _ := os.ReadFile(filepath.Join(dir, "SOFTWARE.md"))
			if string(got) != want {
				err = fmt.Errorf("%s/SOFTWARE.md is out of date (run: builder report %s)", dir, dir)
			}
		}
		if err != nil {
			errs = append(errs, err)
			continue
		}
		fmt.Printf("%s: ok\n", img.Name)
	}
	return errors.Join(errs...)
}

func cmdReport(args []string) error {
	fs := flag.NewFlagSet("report", flag.ExitOnError)
	var c common
	c.register(fs)
	fs.Parse(args)
	for _, dir := range fs.Args() {
		img, cat, runner, err := load(&c, dir)
		if err != nil {
			return err
		}
		lock, err := config.LoadLock(dir)
		if err == nil {
			err = lock.Matches(cat, img, runner)
		}
		if err != nil {
			return err
		}
		if err := writeReport(&c, img, cat, lock); err != nil {
			return err
		}
	}
	return nil
}

func prepare(c *common, dir, out string) (*config.Image, string, string, error) {
	img, cat, runner, err := load(c, dir)
	if err != nil {
		return nil, "", "", err
	}
	lock, err := config.LoadLock(dir)
	if err == nil {
		err = lock.Matches(cat, img, runner)
	}
	if err != nil {
		return nil, "", "", err
	}
	if out == "" {
		out = filepath.Join("build", img.Name)
	}
	hash, err := generate.Generate(generate.Input{TemplateDir: c.template, Image: img, Catalog: cat, Lock: lock}, out)
	if err != nil {
		return nil, "", "", err
	}
	return img, out, runner + "-" + hash, nil
}

func cmdGenerate(args []string) error {
	fs := flag.NewFlagSet("generate", flag.ExitOnError)
	var c common
	c.register(fs)
	out := fs.String("o", "", "output directory (default build/<image-name>)")
	fs.Parse(args)
	if fs.NArg() != 1 {
		return errors.New("exactly one image directory expected")
	}
	img, dir, tag, err := prepare(&c, fs.Arg(0), *out)
	if err != nil {
		return err
	}
	fmt.Fprintf(os.Stderr, "build context for %s written to %s\n", img.Name, dir)
	fmt.Println(tag)
	return nil
}

func cmdBuild(args []string) error {
	fs := flag.NewFlagSet("build", flag.ExitOnError)
	var c common
	c.register(fs)
	out := fs.String("o", "", "build context directory (default build/<image-name>)")
	registry := fs.String("registry", "", "registry login server for tags, e.g. myacr.azurecr.io")
	acr := fs.String("acr", "", "build remotely with ACR Tasks in this registry (no local Docker needed; implies push)")
	push := fs.Bool("push", false, "push the image (local buildx build)")
	extraTags := fs.String("tags", "latest", "extra comma-separated tags besides the content tag")
	platform := fs.String("platform", "linux/amd64", "target platform")
	fs.Parse(args)
	if fs.NArg() != 1 {
		return errors.New("exactly one image directory expected")
	}
	img, dir, tag, err := prepare(&c, fs.Arg(0), *out)
	if err != nil {
		return err
	}
	tags := []string{tag}
	for _, t := range strings.Split(*extraTags, ",") {
		if t = strings.TrimSpace(t); t != "" {
			tags = append(tags, t)
		}
	}
	var cmd *exec.Cmd
	if *acr != "" {
		a := []string{"acr", "build", "--registry", *acr, "--platform", *platform, "--file", filepath.Join(dir, "Dockerfile")}
		for _, t := range tags {
			a = append(a, "--image", img.Name+":"+t)
		}
		cmd = exec.Command("az", append(a, dir)...)
	} else {
		a := []string{"buildx", "build", "--platform", *platform}
		for _, t := range tags {
			ref := img.Name + ":" + t
			if *registry != "" {
				ref = strings.TrimSuffix(*registry, "/") + "/" + ref
			}
			a = append(a, "--tag", ref)
		}
		if *push {
			a = append(a, "--push")
		} else {
			a = append(a, "--load")
		}
		cmd = exec.Command("docker", append(a, dir)...)
	}
	fmt.Fprintf(os.Stderr, "+ %s\n", strings.Join(cmd.Args, " "))
	cmd.Stdout, cmd.Stderr = os.Stderr, os.Stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("build failed: %w", err)
	}
	fmt.Println(tag)
	return nil
}

func cmdTools(args []string) error {
	fs := flag.NewFlagSet("tools", flag.ExitOnError)
	var c common
	c.register(fs)
	fs.Parse(args)
	cat, err := c.catalog()
	if err != nil {
		return err
	}
	names := make([]string, 0, len(cat))
	for n := range cat {
		names = append(names, n)
	}
	sort.Strings(names)
	for _, n := range names {
		t := cat[n]
		kind := ""
		if t.Toolcache {
			kind = " [toolcache]"
		}
		fmt.Printf("%-12s default %-8s %s%s  (%s)\n", n, t.Default, t.Description, kind, t.Dir)
	}
	return nil
}
