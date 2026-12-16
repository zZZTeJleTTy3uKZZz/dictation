package localdict

import (
	"context"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/speech"
)

// recognitionDeadline даёт одни и те же сроки первому разбору и любому повтору:
// связь — десять секунд (клиент распознавания), ответ — тридцать, а после трёх
// минут звука — ещё десять за каждую лишнюю минуту. Решение владельца 16.12.
//
// Раньше повторные пути держали свой контекст по десять минут, и недоступный
// сервис оставлял запись в «обработке». Теперь срок считается по той же записи
// и по тем же правилам, что и у обычного разбора. Более ранний срок вызывающего
// остаётся главным: отмена службы и человека не отменяются этим сроком.
func recognitionDeadline(ctx context.Context, audio string) (context.Context, context.CancelFunc) {
	return context.WithTimeout(ctx, speech.WaitForPath(audio, speech.CloudWait))
}

// finishRetryWithError уводит плашку из processing после неудачного повтора.
//
// Повтор приходит уже после итога исходной фразы, поэтому CAS первого итога
// может не сработать, а окно между тем ставит processing. Здесь итог плашки
// отдаётся явно: человек не должен смотреть на вечный «Обрабатываю».
func (a *App) finishRetryWithError(reason string) {
	a.mu.Lock()
	if a.state.Stage == "processing" {
		a.state.Stage, a.state.Trouble = "error", reason
	}
	seconds := a.state.Seconds
	a.mu.Unlock()
	a.overlayFinalized.Store(true)
	a.setOverlay(OverlayState{Visible: true, Stage: "error", Seconds: seconds})
}
