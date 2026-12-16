package localdict

import (
	"strings"
)

// retranscribe разбирает запись истории заново — в фоне, по просьбе окна.
//
// Звук уже на диске: человек мог потерять текст (отказал распознаватель, не было
// сети, текст стёрли), но голос остался, и повторный разбор возвращает его.
// Ошибка не удаляет запись: причина ложится в error, и человек может попробовать
// ещё раз. Срок повтора — тот же, что у обычного разбора (решение владельца
// 16.12): недоступный сервис не держит запись в «обработке».
func (a *App) retranscribe(id, audio string) {
	ctx, cancel := recognitionDeadline(a.ctx, audio)
	defer cancel()
	result, err := a.TranscribeFile(ctx, audio)
	a.mu.Lock()
	index, found := a.findHistoryLocked(id)
	if !found {
		a.mu.Unlock()
		return
	}
	entry := &a.state.History[index]
	reason := ""
	switch {
	case err != nil:
		entry.Status, entry.Error = statusError, failureReason(err)
		reason = entry.Error
	case strings.TrimSpace(result.Text) == "":
		entry.Status, entry.Error = statusError, "распознавание не удалось"
		reason = entry.Error
	default:
		entry.Status, entry.Error = statusDone, ""
		entry.Text = strings.TrimSpace(result.Text)
		if result.Seconds > 0 {
			entry.Seconds = result.Seconds
		}
	}
	if err := a.saveHistoryLocked(); err != nil {
		a.sessionLog("history-write-failed", err.Error())
	}
	a.sessionLog("retranscribe", "id="+id+" status="+entry.Status)
	a.mu.Unlock()
	if reason != "" {
		a.finishRetryWithError(reason)
	}
}
