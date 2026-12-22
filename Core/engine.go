package engine

import (
	"errors"
	"os"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"sync"
	"time"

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

func Version() string {
	return core.Version()
}
