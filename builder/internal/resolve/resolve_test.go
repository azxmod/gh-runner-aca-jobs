package resolve

import "testing"

func TestMatchesPrefix(t *testing.T) {
	cases := []struct {
		spec, v string
		want    bool
	}{
		{"24", "v24.11.1", true},
		{"24", "v240.0.0", false},
		{"24", "v2.4.0", false},
		{"24.11", "v24.11.1", true},
		{"24.11", "v24.1.0", false},
		{"1.27", "go1.27", true},
		{"1.27", "go1.27.4", true},
		{"1.27", "go1.2.7", false},
		{"1.27.0", "go1.27", true},
		{"1.27.4", "go1.27.4", true},
		{"1.27.4", "go1.27.40", false},
	}
	for _, c := range cases {
		if got := matchesPrefix(c.spec, c.v); got != c.want {
			t.Errorf("matchesPrefix(%q, %q) = %v, want %v", c.spec, c.v, got, c.want)
		}
	}
}

func TestNewest(t *testing.T) {
	vs := []string{"go1.27", "go1.27.10", "go1.27.9", "go1.28rc1", "go1.26.5"}
	got, ok := newest(vs, func(v string) bool { return matchesPrefix("1.27", v) })
	if !ok || got != "go1.27.10" {
		t.Fatalf("newest = %q, want go1.27.10", got)
	}
}

func TestCompareVersions(t *testing.T) {
	if compareVersions("v24.10.0", "v24.9.9") != 1 {
		t.Error("24.10.0 should be newer than 24.9.9")
	}
	if compareVersions("1.27", "1.27.0") != 0 {
		t.Error("1.27 == 1.27.0")
	}
}

func TestDecodeText(t *testing.T) {
	utf16le := []byte{0xff, 0xfe, 'a', 0, 'b', 0, '\r', 0, '\n', 0}
	if got := decodeText(utf16le); got != "ab\r\n" {
		t.Fatalf("utf16: got %q", got)
	}
	if got := decodeText([]byte("\xef\xbb\xbfab")); got != "ab" {
		t.Fatalf("utf8 bom: got %q", got)
	}
}
