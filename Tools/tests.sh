#!/bin/bash
cd "$(dirname "$0")/.."
failed=0
swiftc -o /tmp/check Shared/*.swift Tools/check/main.swift && /tmp/check /tmp/configs || failed=1
cd Core
go get github.com/xtls/xray-core@$XRAY && go mod tidy && go test -c -o /tmp/engine.test . || exit 1
export NYROK_CONFIGS=/tmp/configs
/tmp/engine.test -test.run TestConfigsBuild || failed=1
/tmp/engine.test -test.v -test.run TestProbe -test.timeout 1m || failed=1
sudo -E /tmp/engine.test -test.v -test.run TestDNSThroughTunnel -test.timeout 1m || failed=1
for link in live-vless live-shadowsocks live-trojan live-vmess live-vless-russiaDirect; do
  NYROK_LINK=$link sudo -E /tmp/engine.test -test.v -test.run TestTunnel -test.timeout 1m > /tmp/log 2>&1 || failed=1
  grep -E "RESULT|FAIL|engine_test|panic" /tmp/log || true
done
exit $failed
