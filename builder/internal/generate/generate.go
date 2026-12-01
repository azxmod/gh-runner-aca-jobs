// Package generate turns an image definition + lock file into a self-contained Docker build
// context: a multi-stage Dockerfile (base runner stage, one isolated stage per tool version,
// final stage), the tool scripts it uses, and SOFTWARE.md.
package generate

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"text/template"

	"github.com/azxmod/gh-runner-aca-jobs/builder/internal/config"
)

// ToolcacheDir is where toolcache tools are installed (same path as GitHub-hosted runners).
const ToolcacheDir = "/opt/hostedtoolcache"

var fromRe = regexp.MustCompile(`(?m)^FROM\s+(ghcr\.io/actions/actions-runner:(\S+))\s*$`)

// RunnerBase reads <template>/runner/Dockerfile and returns its content and the runner version.
func RunnerBase(templateDir string) (dockerfile, version string, err error) {
	b, err := os.ReadFile(filepath.Join(templateDir, "runner", "Dockerfile"))
	if err != nil {
		return "", "", err
	}
	m := fromRe.FindSubmatch(b)
	if m == nil {
		return "", "", fmt.Errorf("runner/Dockerfile: no 'FROM ghcr.io/actions/actions-runner:<version>' line")
	}
	return string(b), string(m[2]), nil
}

// Input is everything needed to generate a build context.
type Input struct {
	TemplateDir string
	Image       *config.Image
	Catalog     config.Catalog
	Lock        *config.Lock
}

type stage struct {
	Name     string
	Tool     *config.Tool
	Locked   config.LockedTool
	BuildApt []string
	Env      string // shell-quoted env assignments for install.sh
}

type finalData struct {
	Base       string
	Stages     []stage
	Apt        []string
	Env        [][2]string
	Path       []string
	HasCache   bool
	Toolcache  string
	Tests      []stage
	Labels     [][2]string
	ImageTitle string
}

// Generate writes the build context into outDir and returns a content hash (usable as a tag).
func Generate(in Input, outDir string) (string, error) {
	base, _, err := RunnerBase(in.TemplateDir)
	if err != nil {
		return "", err
	}
	// Turn the runner Dockerfile into the "base" stage.
	base = fromRe.ReplaceAllString(base, "FROM $1 AS base")

	d := finalData{Base: strings.TrimSpace(base), Toolcache: ToolcacheDir, ImageTitle: in.Image.Name}
	apt := map[string]bool{}
	for _, p := range in.Image.Apt {
		apt[p] = true
	}
	var toolSummary []string

	for _, name := range in.Image.ToolNames() {
		t := in.Catalog[name]
		for _, p := range t.Apt {
			apt[p] = true
		}
		locked := in.Lock.Tools[name]
		var versions []string
		for i, lt := range locked {
			vars := map[string]string{"VERSION": lt.Version}
			for k, v := range lt.Vars {
				vars[k] = v
			}
			if t.Toolcache {
				vars["TOOLCACHE_DIR"] = fmt.Sprintf("%s/%s/%s/x64", ToolcacheDir, t.ToolcacheName, lt.Version)
			}
			s := stage{
				Name:     fmt.Sprintf("tool-%s-%d", name, i),
				Tool:     t,
				Locked:   lt,
				BuildApt: t.BuildApt,
				Env:      shellEnv(vars),
			}
			d.Stages = append(d.Stages, s)
			d.Tests = append(d.Tests, s)
			versions = append(versions, lt.Version)

			if i == 0 { // env/PATH from the default (first) version
				data := struct{ Version, ToolcacheDir string }{lt.Version, vars["TOOLCACHE_DIR"]}
				for _, k := range sortedKeys(t.Env) {
					v, err := render(t.Env[k], data)
					if err != nil {
						return "", fmt.Errorf("tool %s env %s: %w", name, k, err)
					}
					d.Env = append(d.Env, [2]string{k, v})
				}
				for _, p := range t.Path {
					v, err := render(p, data)
					if err != nil {
						return "", fmt.Errorf("tool %s path: %w", name, err)
					}
					d.Path = append(d.Path, v)
				}
			}
		}
		if t.Toolcache {
			d.HasCache = true
		}
		toolSummary = append(toolSummary, name+"="+strings.Join(versions, ","))
	}
	for _, k := range sortedKeys(in.Image.Env) {
		d.Env = append(d.Env, [2]string{k, in.Image.Env[k]})
	}
	for p := range apt {
		d.Apt = append(d.Apt, p)
	}
	sort.Strings(d.Apt)
	d.Labels = [][2]string{
		{"org.opencontainers.image.title", in.Image.Name},
		{"org.opencontainers.image.description", in.Image.Description},
		{"io.github.azxmod.runner-image.runner", in.Lock.Runner},
		{"io.github.azxmod.runner-image.tools", strings.Join(toolSummary, " ")},
	}

	var buf bytes.Buffer
	if err := dockerfileTmpl.Execute(&buf, d); err != nil {
		return "", err
	}

	if err := os.RemoveAll(outDir); err != nil {
		return "", err
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return "", err
	}
	files := map[string][]byte{
		"Dockerfile":  buf.Bytes(),
		"SOFTWARE.md": []byte(Report(in)),
	}
	ep, err := os.ReadFile(filepath.Join(in.TemplateDir, "runner", "entrypoint.sh"))
	if err != nil {
		return "", err
	}
	files["entrypoint.sh"] = ep
	for _, name := range in.Image.ToolNames() {
		t := in.Catalog[name]
		err := filepath.WalkDir(t.Dir, func(p string, e fs.DirEntry, err error) error {
			if err != nil || e.IsDir() {
				return err
			}
			rel, _ := filepath.Rel(t.Dir, p)
			b, err := os.ReadFile(p)
			if err != nil {
				return err
			}
			files[filepath.Join("tools", name, rel)] = b
			return nil
		})
		if err != nil {
			return "", err
		}
	}

	// Write files and hash them in a stable order.
	h := sha256.New()
	for _, rel := range sortedKeys(files) {
		p := filepath.Join(outDir, rel)
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			return "", err
		}
		mode := os.FileMode(0o644)
		if strings.HasSuffix(rel, ".sh") {
			mode = 0o755
		}
		if err := os.WriteFile(p, files[rel], mode); err != nil {
			return "", err
		}
		fmt.Fprintf(h, "%s\x00%d\x00", rel, len(files[rel]))
		h.Write(files[rel])
	}
	return hex.EncodeToString(h.Sum(nil))[:12], nil
}

func render(s string, data any) (string, error) {
	t, err := template.New("v").Option("missingkey=error").Parse(s)
	if err != nil {
		return "", err
	}
	var b strings.Builder
	if err := t.Execute(&b, data); err != nil {
		return "", err
	}
	return b.String(), nil
}

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

func shellQuote(s string) string { return "'" + strings.ReplaceAll(s, "'", `'\''`) + "'" }

func shellEnv(vars map[string]string) string {
	var parts []string
	for _, k := range sortedKeys(vars) {
		parts = append(parts, k+"="+shellQuote(vars[k]))
	}
	return strings.Join(parts, " ")
}

func dockerQuote(s string) string {
	return `"` + strings.NewReplacer(`\`, `\\`, `"`, `\"`).Replace(s) + `"`
}

var dockerfileTmpl = template.Must(template.New("Dockerfile").Funcs(template.FuncMap{
	"join": strings.Join,
	"q":    dockerQuote,
}).Parse(`# syntax=docker/dockerfile:1
# GENERATED by gh-runner-aca-jobs builder - do not edit. Image: {{.ImageTitle}}

# ---- base: runner/Dockerfile ------------------------------------------------------
{{.Base}}

{{range .Stages}}
# ---- {{.Tool.Name}} {{.Locked.Version}} (isolated stage; only /out is copied to the final image)
FROM base AS {{.Name}}
USER root
{{- if .BuildApt}}
RUN apt-get update && apt-get install -y --no-install-recommends {{join .BuildApt " "}} && rm -rf /var/lib/apt/lists/*
{{- end}}
COPY tools/{{.Tool.Name}}/ /tool/
RUN mkdir -p /out && cd /tool && DESTDIR=/out {{.Env}} bash ./install.sh
{{end}}
# ---- final --------------------------------------------------------------------------
FROM base AS final
USER root
{{- if .Apt}}
RUN apt-get update && apt-get install -y --no-install-recommends {{join .Apt " "}} && rm -rf /var/lib/apt/lists/*
{{- end}}
{{- range .Stages}}
COPY --from={{.Name}} /out/ /
{{- end}}
{{- if .HasCache}}
RUN mkdir -p {{.Toolcache}} && chown -R runner:docker {{.Toolcache}}
ENV RUNNER_TOOL_CACHE={{.Toolcache}} AGENT_TOOLSDIRECTORY={{.Toolcache}}
{{- end}}
{{- range .Env}}
ENV {{index . 0}}={{q (index . 1)}}
{{- end}}
{{- if .Path}}
ENV PATH="{{join .Path ":"}}:${PATH}"
{{- end}}
COPY SOFTWARE.md /opt/runner-image/SOFTWARE.md
{{- range .Tests}}
COPY tools/{{.Tool.Name}}/test.sh /opt/runner-image/tests/{{.Tool.Name}}.sh
{{- end}}
{{- range .Labels}}
LABEL {{index . 0}}={{q (index . 1)}}
{{- end}}

USER runner
WORKDIR /home/runner
# Smoke-test every tool as the runner user - a broken tool fails the build.
{{- range .Tests}}
RUN {{.Env}} bash /opt/runner-image/tests/{{.Tool.Name}}.sh
{{- end}}
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
`))
