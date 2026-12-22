//go:build darwin

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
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

const webAddress = "127.0.0.1:21000"

func TestServer(t *testing.T) {
	if os.Getenv("NYROK_SERVER") == "" {
		t.Skip("helper process")
	}
	go http.ListenAndServe(webAddress, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/big" {
			chunk := make([]byte, 1<<16)
			for range 1600 {
				w.Write(chunk)
			}
			return
		}
		fmt.Fprint(w, reply)
	}))
	parsed, err := serial.LoadJSONConfig(strings.NewReader(load(t, "testdata/server.json")))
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
	select {}
}

func startServer(t *testing.T) {
	server := exec.Command(os.Args[0], "-test.run", "^TestServer$")
	server.Env = append(os.Environ(), "NYROK_SERVER=1")
	if err := server.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		server.Process.Kill()
		server.Wait()
	})
	for _, port := range []string{"21000", "21001", "21002", "21003", "21004"} {
		for attempt := 0; ; attempt++ {
			connection, err := net.Dial("tcp", "127.0.0.1:"+port)
			if err == nil {
				connection.Close()
				break
			}
			if attempt == 100 {
				t.Fatal(err)
			}
			time.Sleep(50 * time.Millisecond)
		}
	}
}

var footprintLine = regexp.MustCompile(`(phys_footprint(?:_peak)?): ([0-9.]+) (KB|MB|GB)`)

func footprint(t *testing.T) (now, peak float64) {
	out, err := exec.Command("/usr/bin/footprint", "-p", strconv.Itoa(os.Getpid())).CombinedOutput()
	if err != nil {
		t.Fatalf("%v %s", err, out)
	}
	for _, match := range footprintLine.FindAllStringSubmatch(string(out), -1) {
		value, _ := strconv.ParseFloat(match[2], 64)
		value *= map[string]float64{"KB": 1.0 / 1024, "MB": 1, "GB": 1024}[match[3]]
		if match[1] == "phys_footprint" {
			now = value
		} else {
			peak = value
		}
	}
	if now == 0 {
		t.Fatalf("no footprint in %s", out)
	}
	return now, peak
}

func fetch(client *http.Client, path string) (int, string, error) {
	request, _ := http.NewRequest("GET", "http://1.2.3.4"+path, nil)
	request.Host = "example.com"
	response, err := client.Do(request)
	if err != nil {
		return 0, "", err
	}
	defer response.Body.Close()
	head := make([]byte, len(reply))
	n, _ := io.ReadFull(response.Body, head)
	rest, err := io.Copy(io.Discard, response.Body)
	return n + int(rest), string(head[:n]), err
}

func TestTunnel(t *testing.T) {
	if os.Geteuid() != 0 {
		t.Skip("needs root")
	}
	startServer(t)
	fd, name := openTun(t)
	defer unix.Close(fd)
	run(t, "ifconfig", name, "172.19.0.1", "172.19.0.2", "mtu", "1500", "up")
	run(t, "route", "-n", "add", "-net", "1.2.3.0/24", "-interface", name)
	link := os.Getenv("NYROK_LINK")
	config := load(t, filepath.Join(os.Getenv("NYROK_CONFIGS"), link+".json"))
	before, _ := footprint(t)
	if err := Start(config, fd, assets(t)); err != nil {
		t.Fatal(err)
	}
	defer Stop()
	started, _ := footprint(t)
	client := &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
	if _, body, err := fetch(client, "/"); err != nil || body != reply {
		t.Fatalf("got %q %v", body, err)
	}
	begin := time.Now()
	var group sync.WaitGroup
	for range 8 {
		group.Add(1)
		go func() {
			defer group.Done()
			if size, _, err := fetch(client, "/big"); err != nil || size != 1600<<16 {
				t.Errorf("got %d bytes, %v", size, err)
			}
		}()
	}
	group.Wait()
	spent := time.Since(begin)
	after, peak := footprint(t)
	t.Logf("RESULT %s: 800 MB in %v, memory before %.0f, started %.0f, after %.0f, peak %.0f MB", link, spent.Round(time.Millisecond), before, started, after, peak)
	if peak > 50 {
		t.Errorf("peak memory %.0f MB is over the iPhone limit", peak)
	}
}

func TestProbe(t *testing.T) {
	startServer(t)
	var group sync.WaitGroup
	for _, name := range []string{"live-vless", "live-shadowsocks", "live-trojan", "live-vmess"} {
		config := load(t, filepath.Join(os.Getenv("NYROK_CONFIGS"), name+"-probe.json"))
		for range 4 {
			group.Add(1)
			go func() {
				defer group.Done()
				spent, err := Probe(config, "http://1.2.3.4/", 5000)
				if err != nil || spent < 1 {
					t.Errorf("%s: %d %v", name, spent, err)
				}
			}()
		}
	}
	group.Wait()
	closed := strings.Replace(load(t, filepath.Join(os.Getenv("NYROK_CONFIGS"), "live-vless-probe.json")), "21001", "21999", 1)
	begin := time.Now()
	if spent, err := Probe(closed, "http://1.2.3.4/", 3000); err == nil {
		t.Errorf("dead server answered in %d", spent)
	}
	if time.Since(begin) > 5*time.Second {
		t.Errorf("dead server took %v", time.Since(begin))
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
