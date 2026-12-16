//go:build windows

package localdict

import (
	"context"
	"sync"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/recorder"
	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/settingsapi"
)

var adaptOnce sync.Once

// AdaptStartup связывает ядро настроек с тем, что умеет только служба.
//
// Кто здесь кто: ядро настроек (settingsapi) одно на все окна и не знает о
// Windows; служба диктовки знает всё о машине, но живёт только на Windows.
// Связывает их служба — сама, а не через импорт: обратный импорт из recorder в
// settingsapi был бы кольцом. Кольцо обходится так: зовутся функции ядра, а не
// наоборот.
//
// Звать надо из КАЖДОЙ программы, которая ходит в settingsapi, а не только из
// службы: их несколько (meetdigest-core, окно на Flutter, окно на WebView2,
// значок), и каждая живёт своим процессом. Забыть одну — значит показать в ней
// «экран один» и «повтор делает ядро телефона»: хуже, чем было на master, где
// окно звало recorder.Monitors() само.
func AdaptStartup() {
	adaptOnce.Do(func() {
		settingsapi.SetScreens(func() []settingsapi.Monitor {
			found := recorder.Monitors()
			made := make([]settingsapi.Monitor, 0, len(found))
			for _, one := range found {
				made = append(made, settingsapi.Monitor{Width: one.Width, Height: one.Height})
			}
			return made
		})
		settingsapi.SetRetry(func(audio string) error {
			return RetryRecording(context.Background(), audio)
		})
	})
}

// init — подстраховка от забытого вызова в main.
//
// Любая Windows-программа, которая трогает settingsapi, импортирует этот пакет
// ради настроек диктовки; значит хуки встанут до первой строки её main, и
// отдельный вызов там не обязателен. Явные вызовы всё же стоят в main у
// cmd/core и cmd/window — так связь видна там, где её читают.
//
// Сторож: TestЯдроУзнаётЭкраныИПовтор (cmd/core) и TestОкноУзнаётЭкраныИПовтор
// (cmd/window), тег windows, задание go-win-check.
func init() { AdaptStartup() }
