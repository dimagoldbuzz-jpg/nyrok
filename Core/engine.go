package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"time"

	xnet "github.com/xtls/xray-core/common/net"
	"github.com/xtls/xray-core/core"
	"github.com/xtls/xray-core/infra/conf/serial"
	_ "github.com/xtls/xray-core/main/distro/all"
)

const (
	memoryLimit = 32 << 20
	gcPercent   = 20
	idleLimit   = 4 << 20
	trimEvery   = 5 * time.Second
)

var (
	mu       sync.Mutex
	instance *core.Instance
	trimOnce sync.Once
)

func trim() {
	for range time.Tick(trimEvery) {
		var m runtime.MemStats
		runtime.ReadMemStats(&m)
		if m.HeapIdle-m.HeapReleased > idleLimit {
			debug.FreeOSMemory()
		}
	}
}

func Start(config string, fd int, assets string) error {
	mu.Lock()
	defer mu.Unlock()
	if instance != nil {
		return errors.New("already running")
	}
	trimOnce.Do(func() {
		debug.SetGCPercent(gcPercent)
		debug.SetMemoryLimit(memoryLimit)
		go trim()
	})
	os.Setenv("xray.location.asset", assets)
	if fd >= 0 {
		os.Setenv("xray.tun.fd", strconv.Itoa(fd))
	} else {
		os.Unsetenv("xray.tun.fd")
	}
	parsed, err := serial.LoadJSONConfig(strings.NewReader(config))
	if err != nil {
		return err
	}
	created, err := core.New(parsed)
	if err != nil {
		return err
	}
	if err := created.Start(); err != nil {
		created.Close()
		return err
	}
	instance = created
	debug.FreeOSMemory()
	return nil
}

func Stop() error {
	mu.Lock()
	defer mu.Unlock()
	if instance == nil {
		return nil
	}
	err := instance.Close()
	instance = nil
	debug.FreeOSMemory()
	return err
}

func Probe(config string, target string, timeout int) (int, error) {
	parsed, err := serial.LoadJSONConfig(strings.NewReader(config))
	if err != nil {
		return 0, err
	}
	created, err := core.New(parsed)
	if err != nil {
		return 0, err
	}
	defer created.Close()
	if err := created.Start(); err != nil {
		return 0, err
	}
	limit := time.Duration(timeout) * time.Millisecond
	ctx, cancel := context.WithTimeout(context.Background(), limit)
	defer cancel()
	transport := &http.Transport{
		TLSHandshakeTimeout: limit,
		DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
			place, err := xnet.ParseDestination(network + ":" + address)
			if err != nil {
				return nil, err
			}
			return core.Dial(ctx, created, place)
		},
	}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport}
	best := 0
	for range 2 {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
		if err != nil {
			return 0, err
		}
		begin := time.Now()
		response, err := client.Do(request)
		if err != nil {
			if best > 0 {
				break
			}
			return 0, err
		}
		io.Copy(io.Discard, io.LimitReader(response.Body, 1<<16))
		response.Body.Close()
		if response.StatusCode >= 400 {
			return 0, errors.New(response.Status)
		}
		spent := max(1, int(time.Since(begin).Milliseconds()))
		if best == 0 || spent < best {
			best = spent
		}
	}
	return best, nil
}

func Version() string {
	return core.Version()
}
