# Nyrok

VPN-клиент для iPhone. Глобус из точек, список серверов, подписки. Ядро Xray.

Серверов внутри нет, нужна своя подписка или сервер.

## Установка

1. Скачай `Nyrok.ipa` в разделе Releases.
2. Подпиши в ESign или Feather. Профиль должен иметь право Network Extension.
3. Расширения при подписи не удаляй, в них VPN-модуль.

Нужна iOS 16 или новее.

## Что понимает

VLESS (Reality, XHTTP, WebSocket, gRPC, HTTPUpgrade), VMess, Trojan, Shadowsocks, Hysteria2, SOCKS, JSON Xray, подписки в Base64 и JSON.

## Откат

Каждая версия отмечена тегом. Старые IPA лежат в Releases.

## Чужая работа внутри

- [Xray-core](https://github.com/XTLS/Xray-core), MPL-2.0
- [Natural Earth](https://www.naturalearthdata.com), общественное достояние
- [flag-icons](https://github.com/lipis/flag-icons), MIT
- [v2fly/geoip](https://github.com/v2fly/geoip), CC BY-SA 4.0
- [v2fly/domain-list-community](https://github.com/v2fly/domain-list-community), MIT

Иконки вставки и сканера взяты из [Telegram iOS](https://github.com/TelegramMessenger/Telegram-iOS).
