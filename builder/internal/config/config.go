// Package config loads tool definitions (tools/<name>/tool.yaml), image definitions
// (<image>/image.yaml) and lock files (<image>/image.lock.json).
package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"

	"gopkg.in/yaml.v3"
)

// Tool is a reusable install recipe: tools/<name>/{tool.yaml,install.sh,test.sh}.
type Tool struct {
	Name        string `yaml:"name"`
	Description string `yaml:"description"`
	// Resolver turns a version spec ("24", "stable", "1.27") into an exact version + download vars.
	Resolver string `yaml:"resolver"`
	// Default version spec when an image lists the tool without a version.
	Default string `yaml:"default"`
	// Toolcache: installed into $RUNNER_TOOL_CACHE/<ToolcacheName>/<version>/x64 so actions/setup-* find it.
	Toolcache     bool   `yaml:"toolcache"`
	ToolcacheName string `yaml:"toolcache_name"`
	// Apt packages needed at runtime (installed in the final image).
	Apt []string `yaml:"apt"`
	// Apt packages needed only while installing (installed in the tool's build stage).
	BuildApt []string `yaml:"build_apt"`
	// Environment variables / PATH entries for the final image. Values may use {{.Version}};
	// for multi-version tools they're taken from the first (default) version.
	Env  map[string]string `yaml:"env"`
	Path []string          `yaml:"path"`
	// Unsupported lists runtime features the tool needs that Container Apps lacks.
	Unsupported []string `yaml:"unsupported"`

	Dir string `yaml:"-"` // directory the tool was loaded from
}

// VersionList accepts either a single string or a list of strings in YAML.
type VersionList []string

func (v *VersionList) UnmarshalYAML(n *yaml.Node) error {
	switch n.Kind {
	case yaml.ScalarNode:
		if n.Value == "" {
			*v = nil
			return nil
		}
		*v = VersionList{n.Value}
		return nil
	case yaml.SequenceNode:
		var s []string
		if err := n.Decode(&s); err != nil {
			return err
		}
		*v = s
		return nil
	}
	return fmt.Errorf("line %d: version must be a string or a list of strings", n.Line)
}

// Image is an image definition: <dir>/image.yaml.
type Image struct {
	Name        string                 `yaml:"name"`        // repository name in the registry
	Description string                 `yaml:"description"` //
	Labels      []string               `yaml:"labels"`      // runner labels this image is meant for (informational)
	Tools       map[string]VersionList `yaml:"tools"`       // tool name -> version spec(s); first = default
	Apt         []string               `yaml:"apt"`         // extra apt packages
	Env         map[string]string      `yaml:"env"`         // extra environment variables

	Dir string `yaml:"-"`
}

// ToolNames returns the image's tools in a stable order.
func (i *Image) ToolNames() []string {
	names := make([]string, 0, len(i.Tools))
	for n := range i.Tools {
		names = append(names, n)
	}
	sort.Strings(names)
	return names
}

// Lock pins every tool version of an image: <dir>/image.lock.json.
type Lock struct {
	Image  string                  `json:"image"`
	Runner string                  `json:"runner"` // actions/runner version of the base image
	Tools  map[string][]LockedTool `json:"tools"`
}

// LockedTool is one resolved version of a tool.
type LockedTool struct {
	Spec    string            `json:"spec"`    // what the image asked for, e.g. "24"
	Version string            `json:"version"` // exact version, e.g. "24.11.1"
	Vars    map[string]string `json:"vars"`    // passed to install.sh as environment variables
}

func readYAML(path string, out any) error {
	b, err := os.ReadFile(path)
	if err != nil {
		return err
	}
	dec := yaml.NewDecoder(strings.NewReader(string(b)))
	dec.KnownFields(true)
	if err := dec.Decode(out); err != nil {
		return fmt.Errorf("%s: %w", path, err)
	}
	return nil
}

// LoadImage reads <dir>/image.yaml.
func LoadImage(dir string) (*Image, error) {
	img := &Image{Dir: dir}
	if err := readYAML(filepath.Join(dir, "image.yaml"), img); err != nil {
		return nil, err
	}
	if img.Name == "" {
		return nil, fmt.Errorf("%s/image.yaml: name is required", dir)
	}
	return img, nil
}

// Catalog is the set of available tools, merged from several directories.
// Later directories override earlier ones (instance tools override the template catalog).
type Catalog map[string]*Tool

// LoadCatalog reads every <dir>/<tool>/tool.yaml from the given directories.
func LoadCatalog(dirs ...string) (Catalog, error) {
	cat := Catalog{}
	for _, d := range dirs {
		entries, err := os.ReadDir(d)
		if errors.Is(err, os.ErrNotExist) {
			continue
		}
		if err != nil {
			return nil, err
		}
		for _, e := range entries {
			if !e.IsDir() || strings.HasPrefix(e.Name(), "_") || strings.HasPrefix(e.Name(), ".") {
				continue
			}
			tdir := filepath.Join(d, e.Name())
			t := &Tool{Dir: tdir}
			if err := readYAML(filepath.Join(tdir, "tool.yaml"), t); err != nil {
				return nil, err
			}
			if t.Name != e.Name() {
				return nil, fmt.Errorf("%s: name %q must match directory name", tdir, t.Name)
			}
			for _, f := range []string{"install.sh", "test.sh"} {
				if _, err := os.Stat(filepath.Join(tdir, f)); err != nil {
					return nil, fmt.Errorf("%s: missing %s", tdir, f)
				}
			}
			if t.Toolcache && t.ToolcacheName == "" {
				t.ToolcacheName = t.Name
			}
			cat[t.Name] = t
		}
	}
	return cat, nil
}

// Validate checks that every tool an image uses exists and is supported.
func (c Catalog) Validate(img *Image) error {
	var errs []error
	for _, name := range img.ToolNames() {
		t, ok := c[name]
		if !ok {
			errs = append(errs, fmt.Errorf("image %s: unknown tool %q", img.Name, name))
			continue
		}
		if len(t.Unsupported) > 0 {
			errs = append(errs, fmt.Errorf("image %s: tool %q needs %s, which Azure Container Apps doesn't provide",
				img.Name, name, strings.Join(t.Unsupported, ", ")))
		}
		if len(img.Tools[name]) > 1 && !t.Toolcache {
			errs = append(errs, fmt.Errorf("image %s: tool %q supports only one version (not a toolcache tool)", img.Name, name))
		}
	}
	return errors.Join(errs...)
}

// Specs returns the version specs for a tool in an image (falling back to the tool default).
func (c Catalog) Specs(img *Image, name string) []string {
	specs := img.Tools[name]
	if len(specs) == 0 {
		return []string{c[name].Default}
	}
	return specs
}

func LockPath(dir string) string { return filepath.Join(dir, "image.lock.json") }

// LoadLock reads the lock file; a missing file yields (nil, nil).
func LoadLock(dir string) (*Lock, error) {
	b, err := os.ReadFile(LockPath(dir))
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	l := &Lock{}
	if err := json.Unmarshal(b, l); err != nil {
		return nil, fmt.Errorf("%s: %w", LockPath(dir), err)
	}
	return l, nil
}

// SaveLock writes the lock file (stable, pretty JSON).
func SaveLock(dir string, l *Lock) error {
	b, err := json.MarshalIndent(l, "", "  ")
	if err != nil {
		return err
	}
	return os.WriteFile(LockPath(dir), append(b, '\n'), 0o644)
}

// Matches reports whether the lock covers exactly the image's current tool specs.
func (l *Lock) Matches(c Catalog, img *Image, runner string) error {
	if l == nil {
		return errors.New("no lock file - run: builder lock " + img.Dir)
	}
	var errs []error
	if l.Runner != runner {
		errs = append(errs, fmt.Errorf("runner version %s in lock, %s in runner/Dockerfile", l.Runner, runner))
	}
	for _, name := range img.ToolNames() {
		specs := c.Specs(img, name)
		got := l.Tools[name]
		if len(got) != len(specs) {
			errs = append(errs, fmt.Errorf("tool %s: lock has %d version(s), image wants %d", name, len(got), len(specs)))
			continue
		}
		for i, s := range specs {
			if got[i].Spec != s {
				errs = append(errs, fmt.Errorf("tool %s: lock pins spec %q, image wants %q", name, got[i].Spec, s))
			}
		}
	}
	for name := range l.Tools {
		if _, ok := img.Tools[name]; !ok {
			errs = append(errs, fmt.Errorf("tool %s is locked but no longer in the image", name))
		}
	}
	if len(errs) > 0 {
		return fmt.Errorf("%s is out of date (run: builder lock %s):\n  %w", LockPath(img.Dir), img.Dir, errors.Join(errs...))
	}
	return nil
}
