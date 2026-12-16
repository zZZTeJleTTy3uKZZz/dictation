// Список моделей для поля «Модель» — одна дверь на две системы.
//
// ЗАЧЕМ. Рядом лежит владелец — internal/providercfg (ModelList: запрос
// GET <адрес>/models, отбор моделей распознавания, слова о пустом списке). Здесь
// только то, что нужно вызывающему: откуда взять адрес и ключ, если он их не
// назвал.
//
// КОМУ. Окну на Windows и на телефоне поле «Модель» в «Своём провайдере»
// предлагает модели, которые сервис назвал сам: иначе человек вписывает модель
// руками, а негодная всплывает посреди диктовки (роутер отвечает 403
// gate_forbidden, Atlas #8539). Спрашивает не экран, а Go: на телефоне —
// действие ядра `models` (mobile.Models), на Windows — ядро настроек
// (`meetdigest-core models <адрес>`). Правило одно.
package speech

import (
	"context"
	"strings"

	"github.com/zZZTeJleTTy3uKZZz/dictation/internal/providercfg"
)

// Models — словарь списка моделей для окна: тот же тип у службы Windows и у
// ядра телефона (mobile.Models). Обе двери отвечают одинаково, и Dart читает
// один набор полей.
type Models = providercfg.Models

// ListModels — модели, которые сервис по адресу предлагает распознаванию.
//
// address — поле «Адрес» окна; пусто значит адрес Groq (его же носит выбранный
// «Groq»). key — поле «Ключ»
// окна; пусто значит сохранённый ключ этого адреса: новый ключ человек ещё не
// сохранял, и спрашивать список прежним — единственное, что можно.
//
// Отказа не бывает: сервис без /models, отказ по ключу и сеть приходят пустым
// списком с причиной в Note (providercfg.NoteOf). Список — подсказка, а
// ручной ввод работает всегда.
func ListModels(ctx context.Context, address, key, proxy string) providercfg.Models {
	address = WhereToAsk(address)
	if strings.TrimSpace(key) == "" {
		// Сохранённый ключ этого адреса — тот, которым дышит диктовка.
		key = KeyForURL(ProvidersPath(), address).Key
	}
	found, err := providercfg.ModelList(ctx, address, key, proxy)
	if err != nil {
		found = providercfg.Models{Note: providercfg.NoteOf(err)}
	}
	return found
}

// WhereToAsk — адрес, по которому спрашивать список: вписанный, иначе адрес
// Groq. Настройки сюда не передаются нарочно: окно спрашивает про то, что
// сейчас стоит в его поле «Адрес», и подставлять чужой адрес из voice.json
// значило бы подсказывать модели не того сервиса.
func WhereToAsk(address string) string {
	if where := strings.TrimSpace(address); where != "" {
		return where
	}
	return GroqBaseURL
}
