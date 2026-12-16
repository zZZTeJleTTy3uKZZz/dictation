module github.com/zZZTeJleTTy3uKZZz/dictation

go 1.27.1

require (
	fyne.io/systray v1.12.2
	github.com/gen2brain/malgo v0.11.26
	github.com/jchv/go-webview2 v0.0.0-20260205173254-56598839c808
	golang.org/x/sys v0.50.0
)

require (
	github.com/godbus/dbus/v5 v5.1.0 // indirect
	github.com/jchv/go-winloader v0.0.0-20250406163304-c1995be93bd1 // indirect
	golang.org/x/net v0.63.0 // indirect

	// Инструмент сборки AAR (gomobile bind, Atlas #8530): пакет mobile не
	// импортирует x/mobile — гомобильная обёртка живёт только в задании CI и в
	// проверке договора. Строка tool держит версию, чтобы bind и AAR сходились
	// на одной и той же; в бинарях Windows её нет.
	golang.org/x/mobile v0.0.0-20261117202452-47699113848a
	golang.org/x/mod v0.43.0 // indirect
	golang.org/x/sync v0.25.0 // indirect
	golang.org/x/tools v0.53.0 // indirect
)

tool golang.org/x/mobile/cmd/gobind
