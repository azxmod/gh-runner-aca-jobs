// Package resolve turns version specs ("24", "1.27", "stable", "lts", "latest") into exact
// versions plus the variables install.sh needs (download URL, checksum, ...).
package resolve

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf16"
)

// Result is one resolved version.
type Result struct {
	Version string
	Vars    map[string]string
}

// Resolver resolves a spec for linux/amd64.
type Resolver func(ctx context.Context, spec string) (Result, error)

// Registry maps tool.yaml "resolver" names to implementations.
var Registry = map[string]Resolver{
	"nodejs":     Node,
	"golang":     Go,
	"chromium":   Chromium,
	"gh":         GH,
	"yq":         YQ,
	"terraform":  Terraform,
	"powershell": PowerShell,
	"azure-cli":  AzureCLI,
}

// Get returns the resolver for a name.
func Get(name string) (Resolver, error) {
	r, ok := Registry[name]
	if !ok {
		names := make([]string, 0, len(Registry))
		for n := range Registry {
			names = append(names, n)
		}
		sort.Strings(names)
		return nil, fmt.Errorf("unknown resolver %q (available: %s)", name, strings.Join(names, ", "))
	}
	return r, nil
}

// --- HTTP helpers --------------------------------------------------------------

var client = &http.Client{Timeout: 60 * time.Second}

func get(ctx context.Context, url string) ([]byte, error) {
	var lastErr error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Duration(attempt) * 2 * time.Second)
		}
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, url, nil)
		if err != nil {
			return nil, err
		}
		req.Header.Set("User-Agent", "gh-runner-aca-jobs-builder")
		if tok := os.Getenv("GITHUB_TOKEN"); tok != "" && strings.HasPrefix(url, "https://api.github.com/") {
			req.Header.Set("Authorization", "Bearer "+tok) // avoids the 60 req/h anonymous limit
		}
		resp, err := client.Do(req)
		if err != nil {
			lastErr = err
			continue
		}
		body, err := io.ReadAll(resp.Body)
		resp.Body.Close()
		if err != nil {
			lastErr = err
			continue
		}
		if resp.StatusCode >= 500 {
			lastErr = fmt.Errorf("GET %s: %s", url, resp.Status)
			continue
		}
		if resp.StatusCode != http.StatusOK {
			return nil, fmt.Errorf("GET %s: %s", url, resp.Status)
		}
		return body, nil
	}
	return nil, lastErr
}

func getJSON(ctx context.Context, url string, out any) error {
	b, err := get(ctx, url)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(b, out); err != nil {
		return fmt.Errorf("GET %s: %w", url, err)
	}
	return nil
}

func exists(ctx context.Context, url string) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, url, nil)
	if err != nil {
		return err
	}
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("HEAD %s: %s", url, resp.Status)
	}
	return nil
}

// --- version matching ------------------------------------------------------------

// parseVersion splits "1.27.4" / "v24.1.0" into numbers. Non-numeric parts end parsing.
func parseVersion(v string) []int {
	v = strings.TrimPrefix(strings.TrimPrefix(v, "v"), "go")
	var out []int
	for _, p := range strings.Split(v, ".") {
		n, err := strconv.Atoi(p)
		if err != nil {
			break
		}
		out = append(out, n)
	}
	return out
}

// compareVersions returns -1, 0 or 1.
func compareVersions(a, b string) int {
	pa, pb := parseVersion(a), parseVersion(b)
	for i := 0; i < len(pa) || i < len(pb); i++ {
		var x, y int
		if i < len(pa) {
			x = pa[i]
		}
		if i < len(pb) {
			y = pb[i]
		}
		if x != y {
			if x < y {
				return -1
			}
			return 1
		}
	}
	return 0
}

// matchesPrefix reports whether version v satisfies a numeric prefix spec: "24" matches 24.x.y,
// "1.27" matches 1.27 and 1.27.x, "1.27.4" matches exactly.
func matchesPrefix(spec, v string) bool {
	ps, pv := parseVersion(spec), parseVersion(v)
	if len(ps) == 0 || len(ps) > len(pv) && !(len(ps) == len(pv)+1 && ps[len(ps)-1] == 0) {
		return false
	}
	for i, n := range ps {
		if i >= len(pv) {
			return n == 0 // "1.27.0" matches Go's "1.27"
		}
		if pv[i] != n {
			return false
		}
	}
	return true
}

// newest returns the highest version among candidates matching keep.
func newest(versions []string, keep func(string) bool) (string, bool) {
	best := ""
	for _, v := range versions {
		if keep(v) && (best == "" || compareVersions(v, best) > 0) {
			best = v
		}
	}
	return best, best != ""
}

// --- Node.js ---------------------------------------------------------------------

// Node resolves "24", "24.11", "24.11.1", "lts" or "latest" from nodejs.org.
func Node(ctx context.Context, spec string) (Result, error) {
	var index []struct {
		Version string `json:"version"`
		LTS     any    `json:"lts"` // false or codename
	}
	if err := getJSON(ctx, "https://nodejs.org/dist/index.json", &index); err != nil {
		return Result{}, err
	}
	var all, lts []string
	for _, r := range index {
		all = append(all, r.Version)
		if s, ok := r.LTS.(string); ok && s != "" {
			lts = append(lts, r.Version)
		}
	}
	var v string
	var ok bool
	switch spec {
	case "latest":
		v, ok = newest(all, func(string) bool { return true })
	case "lts":
		v, ok = newest(lts, func(string) bool { return true })
	default:
		v, ok = newest(all, func(x string) bool { return matchesPrefix(spec, x) })
	}
	if !ok {
		return Result{}, fmt.Errorf("node: no release matches %q", spec)
	}
	ver := strings.TrimPrefix(v, "v")
	file := fmt.Sprintf("node-v%s-linux-x64.tar.xz", ver)
	base := fmt.Sprintf("https://nodejs.org/dist/v%s/", ver)
	sums, err := get(ctx, base+"SHASUMS256.txt")
	if err != nil {
		return Result{}, err
	}
	sha := ""
	sc := bufio.NewScanner(strings.NewReader(string(sums)))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 2 && f[1] == file {
			sha = f[0]
		}
	}
	if sha == "" {
		return Result{}, fmt.Errorf("node %s: no checksum for %s", ver, file)
	}
	return Result{Version: ver, Vars: map[string]string{"URL": base + file, "SHA256": sha}}, nil
}

// --- Go --------------------------------------------------------------------------

// Go resolves "1.27", "1.27.4", "stable"/"latest" from go.dev.
func Go(ctx context.Context, spec string) (Result, error) {
	var rels []struct {
		Version string `json:"version"`
		Stable  bool   `json:"stable"`
		Files   []struct {
			Filename, OS, Arch, Kind, SHA256 string
		} `json:"files"`
	}
	if err := getJSON(ctx, "https://go.dev/dl/?mode=json&include=all", &rels); err != nil {
		return Result{}, err
	}
	var stable []string
	for _, r := range rels {
		if r.Stable {
			stable = append(stable, r.Version)
		}
	}
	var v string
	var ok bool
	if spec == "stable" || spec == "latest" {
		v, ok = newest(stable, func(string) bool { return true })
	} else {
		v, ok = newest(stable, func(x string) bool { return matchesPrefix(spec, x) })
	}
	if !ok {
		return Result{}, fmt.Errorf("go: no stable release matches %q", spec)
	}
	for _, r := range rels {
		if r.Version != v {
			continue
		}
		for _, f := range r.Files {
			if f.OS == "linux" && f.Arch == "amd64" && f.Kind == "archive" {
				return Result{
					Version: strings.TrimPrefix(v, "go"),
					Vars:    map[string]string{"URL": "https://go.dev/dl/" + f.Filename, "SHA256": f.SHA256},
				}, nil
			}
		}
	}
	return Result{}, fmt.Errorf("go %s: no linux/amd64 archive", v)
}

// --- GitHub releases (gh, yq, PowerShell) ------------------------------------------

// githubRelease picks the newest non-prerelease release of owner/repo matching spec
// ("latest"/"stable" or a numeric prefix) and returns its version (tag without "v").
func githubRelease(ctx context.Context, repo, spec string) (string, error) {
	var rels []struct {
		TagName    string `json:"tag_name"`
		Draft      bool   `json:"draft"`
		Prerelease bool   `json:"prerelease"`
	}
	if err := getJSON(ctx, "https://api.github.com/repos/"+repo+"/releases?per_page=100", &rels); err != nil {
		return "", err
	}
	var versions []string
	for _, r := range rels {
		if !r.Draft && !r.Prerelease {
			versions = append(versions, strings.TrimPrefix(r.TagName, "v"))
		}
	}
	v, ok := newest(versions, func(x string) bool {
		return spec == "latest" || spec == "stable" || matchesPrefix(spec, x)
	})
	if !ok {
		return "", fmt.Errorf("%s: no release matches %q (only the last 100 releases are searched)", repo, spec)
	}
	return v, nil
}

// decodeText returns UTF-8 text from UTF-8 or BOM-marked UTF-16LE input (PowerShell's
// hashes.sha256 is UTF-16).
func decodeText(b []byte) string {
	if len(b) >= 2 && b[0] == 0xff && b[1] == 0xfe {
		u := make([]uint16, 0, len(b)/2)
		for i := 2; i+1 < len(b); i += 2 {
			u = append(u, uint16(b[i])|uint16(b[i+1])<<8)
		}
		return string(utf16.Decode(u))
	}
	return strings.TrimPrefix(string(b), "\ufeff")
}

// checksumFor finds file in a "<sha256>  <file>" / "<sha256> *<file>" checksum list.
func checksumFor(ctx context.Context, sumsURL, file string) (string, error) {
	b, err := get(ctx, sumsURL)
	if err != nil {
		return "", err
	}
	sc := bufio.NewScanner(strings.NewReader(decodeText(b)))
	for sc.Scan() {
		f := strings.Fields(sc.Text())
		if len(f) == 2 && strings.TrimPrefix(f[1], "*") == file && len(f[0]) == 64 {
			return strings.ToLower(f[0]), nil
		}
	}
	return "", fmt.Errorf("%s not listed in %s", file, sumsURL)
}

// GH resolves the GitHub CLI ("latest", "2", "2.83", "2.83.1") from cli/cli releases.
func GH(ctx context.Context, spec string) (Result, error) {
	v, err := githubRelease(ctx, "cli/cli", spec)
	if err != nil {
		return Result{}, err
	}
	base := fmt.Sprintf("https://github.com/cli/cli/releases/download/v%s/", v)
	file := fmt.Sprintf("gh_%s_linux_amd64.tar.gz", v)
	sum, err := checksumFor(ctx, base+fmt.Sprintf("gh_%s_checksums.txt", v), file)
	if err != nil {
		return Result{}, err
	}
	return Result{Version: v, Vars: map[string]string{"URL": base + file, "SHA256": sum}}, nil
}

// YQ resolves mikefarah/yq (the Go yq that GitHub-hosted runners ship). Its "checksums" file
// lists many hashes per file; "checksums_hashes_order" says which column is SHA-256.
func YQ(ctx context.Context, spec string) (Result, error) {
	v, err := githubRelease(ctx, "mikefarah/yq", spec)
	if err != nil {
		return Result{}, err
	}
	base := fmt.Sprintf("https://github.com/mikefarah/yq/releases/download/v%s/", v)
	order, err := get(ctx, base+"checksums_hashes_order")
	if err != nil {
		return Result{}, err
	}
	col := -1
	for i, name := range strings.Fields(string(order)) {
		if name == "SHA-256" {
			col = i
		}
	}
	if col < 0 {
		return Result{}, fmt.Errorf("yq %s: no SHA-256 in checksums_hashes_order", v)
	}
	sums, err := get(ctx, base+"checksums")
	if err != nil {
		return Result{}, err
	}
	sc := bufio.NewScanner(strings.NewReader(string(sums)))
	sc.Buffer(make([]byte, 1<<20), 1<<20)
	for sc.Scan() {
		if f := strings.Fields(sc.Text()); len(f) > col+1 && f[0] == "yq_linux_amd64" {
			return Result{Version: v, Vars: map[string]string{"URL": base + "yq_linux_amd64", "SHA256": f[col+1]}}, nil
		}
	}
	return Result{}, fmt.Errorf("yq %s: yq_linux_amd64 not in checksums", v)
}

// PowerShell resolves PowerShell/PowerShell releases ("latest", "7", "7.5").
func PowerShell(ctx context.Context, spec string) (Result, error) {
	v, err := githubRelease(ctx, "PowerShell/PowerShell", spec)
	if err != nil {
		return Result{}, err
	}
	base := fmt.Sprintf("https://github.com/PowerShell/PowerShell/releases/download/v%s/", v)
	file := fmt.Sprintf("powershell-%s-linux-x64.tar.gz", v)
	sum, err := checksumFor(ctx, base+"hashes.sha256", file)
	if err != nil {
		return Result{}, err
	}
	return Result{Version: v, Vars: map[string]string{"URL": base + file, "SHA256": sum}}, nil
}

// --- Terraform -------------------------------------------------------------------

// Terraform resolves "latest", "1", "1.17" or "1.17.2" (stable releases only) from releases.hashicorp.com.
func Terraform(ctx context.Context, spec string) (Result, error) {
	var idx struct {
		Versions map[string]json.RawMessage `json:"versions"`
	}
	if err := getJSON(ctx, "https://releases.hashicorp.com/terraform/index.json", &idx); err != nil {
		return Result{}, err
	}
	var versions []string
	for k := range idx.Versions {
		if !strings.ContainsAny(k, "-+") { // skip -rc/-beta/-alpha
			versions = append(versions, k)
		}
	}
	v, ok := newest(versions, func(x string) bool {
		return spec == "latest" || spec == "stable" || matchesPrefix(spec, x)
	})
	if !ok {
		return Result{}, fmt.Errorf("terraform: no release matches %q", spec)
	}
	base := fmt.Sprintf("https://releases.hashicorp.com/terraform/%s/", v)
	file := fmt.Sprintf("terraform_%s_linux_amd64.zip", v)
	sum, err := checksumFor(ctx, base+fmt.Sprintf("terraform_%s_SHA256SUMS", v), file)
	if err != nil {
		return Result{}, err
	}
	return Result{Version: v, Vars: map[string]string{"URL": base + file, "SHA256": sum}}, nil
}

// --- Azure CLI -------------------------------------------------------------------

// AzureCLIDistro is the Ubuntu codename of the runner base image (ghcr.io/actions/actions-runner).
const AzureCLIDistro = "noble"

// AzureCLI resolves "latest", "2" or "2.75" to a .deb from Microsoft's azure-cli apt repository
// (the same package GitHub-hosted runners install), with its SHA256 from the Packages index.
func AzureCLI(ctx context.Context, spec string) (Result, error) {
	repo := "https://packages.microsoft.com/repos/azure-cli/"
	b, err := get(ctx, repo+"dists/"+AzureCLIDistro+"/main/binary-amd64/Packages")
	if err != nil {
		return Result{}, err
	}
	type pkg struct{ version, file, sum string }
	pkgs := map[string]pkg{} // upstream version -> package
	var versions []string
	for _, stanza := range strings.Split(string(b), "\n\n") {
		f := map[string]string{}
		for _, line := range strings.Split(stanza, "\n") {
			if k, val, ok := strings.Cut(line, ": "); ok {
				f[k] = strings.TrimSpace(val)
			}
		}
		if f["Package"] != "azure-cli" || f["Filename"] == "" || f["SHA256"] == "" {
			continue
		}
		up, _, _ := strings.Cut(f["Version"], "-") // 2.75.0-1~noble -> 2.75.0
		if _, seen := pkgs[up]; !seen {
			versions = append(versions, up)
		}
		pkgs[up] = pkg{f["Version"], f["Filename"], f["SHA256"]}
	}
	v, ok := newest(versions, func(x string) bool {
		return spec == "latest" || spec == "stable" || matchesPrefix(spec, x)
	})
	if !ok {
		return Result{}, fmt.Errorf("azure-cli: no %s package matches %q", AzureCLIDistro, spec)
	}
	p := pkgs[v]
	return Result{Version: v, Vars: map[string]string{"URL": repo + p.file, "SHA256": p.sum}}, nil
}

// --- Chromium --------------------------------------------------------------------

type cftDownload struct {
	Platform string `json:"platform"`
	URL      string `json:"url"`
}

type cftVersion struct {
	Version   string `json:"version"`
	Revision  string `json:"revision"`
	Downloads struct {
		Chromedriver []cftDownload `json:"chromedriver"`
	} `json:"downloads"`
}

// Chromium resolves "stable", "beta", "dev", "canary" or a milestone ("158") via Chrome for
// Testing, then picks the newest Chromium snapshot build at or below that Chrome's revision
// (the approach actions/runner-images uses), plus the matching chromedriver.
func Chromium(ctx context.Context, spec string) (Result, error) {
	const cft = "https://googlechromelabs.github.io/chrome-for-testing/"
	var cv cftVersion
	if _, err := strconv.Atoi(spec); err == nil {
		var m struct {
			Milestones map[string]cftVersion `json:"milestones"`
		}
		if err := getJSON(ctx, cft+"latest-versions-per-milestone-with-downloads.json", &m); err != nil {
			return Result{}, err
		}
		var ok bool
		if cv, ok = m.Milestones[spec]; !ok {
			return Result{}, fmt.Errorf("chromium: unknown milestone %q", spec)
		}
	} else {
		var c struct {
			Channels map[string]cftVersion `json:"channels"`
		}
		if err := getJSON(ctx, cft+"last-known-good-versions-with-downloads.json", &c); err != nil {
			return Result{}, err
		}
		var ok bool
		if cv, ok = c.Channels[strings.ToUpper(spec[:1])+strings.ToLower(spec[1:])]; !ok {
			return Result{}, fmt.Errorf("chromium: unknown channel %q (stable, beta, dev, canary or a milestone number)", spec)
		}
	}
	driver := ""
	for _, d := range cv.Downloads.Chromedriver {
		if d.Platform == "linux64" {
			driver = d.URL
		}
	}
	if driver == "" {
		return Result{}, fmt.Errorf("chromium: no linux64 chromedriver for Chrome %s", cv.Version)
	}
	target, err := strconv.Atoi(cv.Revision)
	if err != nil {
		return Result{}, fmt.Errorf("chromium: bad revision %q", cv.Revision)
	}
	rev, err := snapshotAtOrBelow(ctx, target)
	if err != nil {
		return Result{}, err
	}
	url := fmt.Sprintf("https://www.googleapis.com/download/storage/v1/b/chromium-browser-snapshots/o/Linux_x64%%2F%d%%2Fchrome-linux.zip?alt=media", rev)
	if err := exists(ctx, url); err != nil {
		return Result{}, fmt.Errorf("chromium snapshot %d: %w", rev, err)
	}
	return Result{
		Version: cv.Version,
		Vars: map[string]string{
			"CHROMIUM_REVISION": strconv.Itoa(rev),
			"CHROMIUM_URL":      url,
			"CHROMEDRIVER_URL":  driver,
		},
	}, nil
}

// snapshotAtOrBelow finds the newest Linux_x64 snapshot revision <= target, widening the
// listing prefix until one is found.
func snapshotAtOrBelow(ctx context.Context, target int) (int, error) {
	t := strconv.Itoa(target)
	for cut := 2; cut <= len(t)-1; cut++ {
		prefix := t[:len(t)-cut]
		best := -1
		token := ""
		for {
			u := "https://www.googleapis.com/storage/v1/b/chromium-browser-snapshots/o?delimiter=/&fields=prefixes,nextPageToken&prefix=Linux_x64/" + prefix
			if token != "" {
				u += "&pageToken=" + token
			}
			var page struct {
				Prefixes      []string `json:"prefixes"`
				NextPageToken string   `json:"nextPageToken"`
			}
			if err := getJSON(ctx, u, &page); err != nil {
				return 0, err
			}
			for _, p := range page.Prefixes {
				parts := strings.Split(strings.TrimSuffix(p, "/"), "/")
				if n, err := strconv.Atoi(parts[len(parts)-1]); err == nil && n <= target && n > best {
					best = n
				}
			}
			if page.NextPageToken == "" {
				break
			}
			token = page.NextPageToken
		}
		if best > 0 {
			return best, nil
		}
	}
	return 0, fmt.Errorf("chromium: no snapshot found at or below revision %d", target)
}
