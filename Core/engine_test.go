//go:build darwin

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
	"golang.org/x/sys/unix"
)

const reply = "through nyrok"

func assets(t *testing.T) string {
	dir, err := filepath.Abs("../Resources/geo")
	if err != nil {
		t.Fatal(err)
	}
	return dir
}

func load(t *testing.T, path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	return string(data)
}

func TestConfigsBuild(t *testing.T) {
	os.Setenv("xray.location.asset", assets(t))
	files, _ := filepath.Glob(filepath.Join(os.Getenv("NYROK_CONFIGS"), "*.json"))
	if len(files) < 10 {
		t.Fatalf("only %d configs", len(files))
	}
	for _, file := range files {
		t.Run(filepath.Base(file), func(t *testing.T) {
			parsed, err := serial.LoadJSONConfig(strings.NewReader(load(t, file)))
			if err != nil {
				t.Fatal(err)
			}
			created, err := core.New(parsed)
			if err != nil {
				t.Fatal(err)
			}
			created.Close()
		})
	}
}

func openTun(t *testing.T) (int, string) {
	fd, err := unix.Socket(unix.AF_SYSTEM, unix.SOCK_DGRAM, 2)
	if err != nil {
		t.Fatal(err)
	}
	info := &unix.CtlInfo{}
	copy(info.Name[:], "com.apple.net.utun_control")
	if err := unix.IoctlCtlInfo(fd, info); err != nil {
		t.Fatal(err)
	}
	if err := unix.Connect(fd, &unix.SockaddrCtl{ID: info.Id, Unit: 0}); err != nil {
		t.Fatal(err)
	}
	name, err := unix.GetsockoptString(fd, 2, 2)
	if err != nil {
		t.Fatal(err)
	}
	return fd, name
}

func run(t *testing.T, name string, args ...string) {
	out, err := exec.Command(name, args...).CombinedOutput()
	if err != nil {
		t.Fatalf("%s %v: %v %s", name, args, err, out)
	}
}

func startServer(t *testing.T, target string) *core.Instance {
	raw := strings.ReplaceAll(load(t, "testdata/server.json"), "TARGET", target)
	parsed, err := serial.LoadJSONConfig(strings.NewReader(raw))
	if err != nil {
		t.Fatal(err)
	}
	server, err := core.New(parsed)
	if err != nil {
		t.Fatal(err)
	}
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	return server
}

func TestTunnel(t *testing.T) {
	if os.Geteuid() != 0 {
		t.Skip("needs root")
	}
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/big" {
			chunk := make([]byte, 1<<16)
			for range 1600 {
				w.Write(chunk)
			}
			return
		}
		fmt.Fprint(w, reply)
	}))
	defer web.Close()
	server := startServer(t, strings.TrimPrefix(web.URL, "http://"))
	defer server.Close()

	fd, name := openTun(t)
	defer unix.Close(fd)
	run(t, "ifconfig", name, "172.19.0.1", "172.19.0.2", "mtu", "1500", "up")
	run(t, "route", "-n", "add", "-net", "1.2.3.0/24", "-interface", name)

	for _, link := range []string{"live-vless", "live-shadowsocks", "live-trojan", "live-vmess"} {
		t.Run(link, func(t *testing.T) {
			config := load(t, filepath.Join(os.Getenv("NYROK_CONFIGS"), link+".json"))
			if err := Start(config, fd, assets(t)); err != nil {
				t.Fatal(err)
			}
			defer Stop()
			client := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
			get := func(path string) []byte {
				request, _ := http.NewRequest("GET", "http://1.2.3.4"+path, nil)
				request.Host = "example.com"
				response, err := client.Do(request)
				if err != nil {
					t.Fatal(err)
				}
				defer response.Body.Close()
				body, err := io.ReadAll(response.Body)
				if err != nil {
					t.Fatal(err)
				}
				return body
			}
			if body := string(get("/")); body != reply {
				t.Fatalf("got %q", body)
			}
			begin := time.Now()
			size := len(get("/big"))
			if size != 1600<<16 {
				t.Fatalf("got %d bytes", size)
			}
			var m runtime.MemStats
			runtime.ReadMemStats(&m)
			t.Logf("%d MB in %v, go memory %d MB", size>>20, time.Since(begin).Round(time.Millisecond), (m.Sys-m.HeapReleased)>>20)
		})
	}
}

func TestDNSThroughTunnel(t *testing.T) {
	if os.Geteuid() != 0 {
		t.Skip("needs root")
	}
	fd, name := openTun(t)
	defer unix.Close(fd)
	run(t, "ifconfig", name, "172.19.1.1", "172.19.1.2", "mtu", "1500", "up")
	run(t, "route", "-n", "add", "-net", "1.2.4.0/24", "-interface", name)
	var config map[string]any
	if err := json.Unmarshal([]byte(load(t, filepath.Join(os.Getenv("NYROK_CONFIGS"), "live-vless.json"))), &config); err != nil {
		t.Fatal(err)
	}
	for _, item := range config["outbounds"].([]any) {
		outbound := item.(map[string]any)
		if outbound["tag"] == "proxy" {
			outbound["protocol"] = "freedom"
			outbound["settings"] = map[string]any{}
			delete(outbound, "streamSettings")
		}
	}
	raw, _ := json.Marshal(config)
	if err := Start(string(raw), fd, assets(t)); err != nil {
		t.Fatal(err)
	}
	defer Stop()
	resolver := &net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, address string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "udp", "1.2.4.53:53")
	}}
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	found, err := resolver.LookupHost(ctx, "one.one.one.one")
	if err != nil {
		t.Fatal(err)
	}
	t.Log(found)
}
