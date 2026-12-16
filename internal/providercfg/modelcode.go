// Что значит отказать модели — словами, которых нет в выпущенном ядре.
//
// ЗАЧЕМ ОТДЕЛЬНЫЙ ФАЙЛ. Код CodeModelForbidden и разбор тела «модель не
// выдана ключу» ждут выпуска ядра speech v0.1.2. Пока тега нет, это
// единственное место, которое переводит такой отказ в вид окна и слова
// человека; когда тег встанет, тело этой функции меняется на
// core.ModelForbidden/CodeModelForbidden, а её вызовы — нет.
//
// ОДНО МЕСТО НА ДВЕ СИСТЕМЫ. Через него ходят и проверка ключа службы Windows
// (Check), и первый запуск телефона (mobile.Prepare) — оба зовут
// providercfg.Check. Строка истории (VerdictForStatus) тела ответа не видит и
// живёт своим словарём: модель из настроек она и так знает.
package providercfg

import (
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	core "github.com/zZZTeJleTTy3uKZZz/dictation/third_party/speech"
)

// modelDenied — ответ «модель недоступна этому ключу» и её наименование.
//
// Формы взяты с живых сервисов: роутер отвечает 403
// {"type":"gate_forbidden","message":"model whisper-large-v3-turbo is not
// granted to project dictation for stt"}, а OpenAI-подражатели — 404 «model `X`
// does not exist» или 403 «not allowed to access model». Строка про путь
// («route/path/endpoint not found») тоже содержит model, но виновата дорога, а
// не модель; «model not found» без имени — ответ сервису без модели. Обе сюда
// не попадают.
func modelDenied(status int, body []byte) (string, bool) {
	switch status {
	case http.StatusForbidden:
		if saysModelNotGranted(body) {
			return modelNamed(body), true
		}
	case http.StatusBadRequest, http.StatusNotFound:
		if saysModelMissing(body) {
			return modelNamed(body), true
		}
	}
	return "", false
}

// ModelDenied — отказ клиента ядра означает «модель недоступна этому ключу».
//
// Тело ответа у ошибки клиента есть (Error.Detail, обрезанное до 400 байт), а
// сообщения роутеров короче. Нужен там, где знают только ошибку, а не ответ:
// строка истории говорит человеку причину, не читая сеть.
func ModelDenied(err error) bool {
	var failed *core.Error
	if !errors.As(err, &failed) {
		return false
	}
	_, denied := modelDenied(failed.Status, []byte(failed.Detail))
	return denied
}

// saysModelNotGranted — 403 про модель, а не про сеть и не про ключ.
func saysModelNotGranted(body []byte) bool {
	said := strings.ToLower(string(body))
	for _, phrase := range []string{
		"gate_forbidden", "not granted", "not allowed to access model", "model_not_allowed",
	} {
		if strings.Contains(said, phrase) {
			return true
		}
	}
	return false
}

// saysModelMissing — 400/404 «такой модели нет».
func saysModelMissing(body []byte) bool {
	said := strings.ToLower(string(body))
	if !strings.Contains(said, "model ") && !strings.Contains(said, " model") {
		return false
	}
	// «model not found» — это адрес без модели, а не модель без имени: так
	// отвечает сервис, которому не пришла сама модель. Имя после model есть —
	// значит речь о конкретной модели (whisper-large-v9), и это уже модель.
	var at int
	if strings.Contains(said, " model") {
		at = strings.Index(said, " model") + len(" model")
	} else {
		at = strings.Index(said, "model") + len("model")
	}
	rest := strings.TrimLeft(said[at:], " `\"'")
	if rest == "" || strings.HasPrefix(rest, "not") || strings.HasPrefix(rest, "does") {
		return false
	}
	if strings.Contains(said, "route") || strings.Contains(said, "path") || strings.Contains(said, "endpoint") {
		return false
	}
	for _, phrase := range []string{"not found", "does not exist", "doesn't exist", "not supported", "unknown model", "invalid model"} {
		if strings.Contains(said, phrase) {
			return true
		}
	}
	return false
}

// ServiceDetail — настоящая причина из тела ответа сервиса одной строкой, без
// ключа: то, что человек видит рядом с нашим вердиктом.
//
// ЗАЧЕМ. Наш разбор говорит, ЧТО значит отказ (ключ, модель, сеть) и что
// делать; тело ответа говорит, ПОЧЕМУ. Их не заменять одно другим: «сервис
// отказал» без причины — это гадание, а тело ответа без нашего разбора — сырой
// JSON. Пусто — сервис не ответил или его тело ничего не добавляет.
//
// ОДНА СТРОКА нарочно: окна рисуют Detail и phone, и onboarding, и подсказку
// телефона; многострочное тело там заняло бы весь экран, а переводы строк
// ломают и сравнение, и журнал. Одна строка, обозначение отказа сверху:
//
//	HTTP 502 Bad Gateway: upstream connect error
//
// Обозначение — свойство отказа, а не наш совет: с ним человек видит, что это
// за ответ (5xx, 4xx), и может прочитать то же самое в журнале сервиса.
//
// Уже коротко и без ключа: тело в ошибке клиента обрезано до Error.Detail (400
// байт), ключ в нём замаскирован самим клиентом (redact).
func ServiceDetail(err error) string {
	var failed *core.Error
	if !errors.As(err, &failed) {
		return ""
	}
	// Код 0 / нет статуса — до сервиса не дошли (сеть, таймаут, TLS): тела у
	// такого отказа нет, и повторять здесь текст нашей же ошибки незачем.
	if failed.Status <= 0 {
		return ""
	}
	detail := strings.TrimSpace(failed.Detail)
	if strings.HasPrefix(failed.Msg, "в ответе распознавания") ||
		strings.HasPrefix(failed.Msg, "ответ сервиса не разобран") {
		// Ответ 2xx, которого не понять: тела с отказом нет, а текст ошибки
		// клиента — про разбор, а не про сервис.
		detail = ""
	}
	label := StatusLabel(failed.Status)
	switch {
	case detail == "" && label == "":
		return ""
	case detail == "":
		return label + ": причина в теле ответа не названа"
	}
	return oneLine(joinLabel(label, detail))
}

// StatusLabel — обозначение отказа, как его называют по коду ответа.
//
// Пусто — кода нет (до сервиса не дошли) или кода не знаем: тогда причина
// показывается без обозначения, а не с выдуманным.
func StatusLabel(status int) string {
	if status < 100 || status > 599 {
		return ""
	}
	name := http.StatusText(status)
	switch {
	case name == "":
		return "HTTP " + strconv.Itoa(status)
	default:
		// 5xx называются заглавными словами стандартной библиотеки («bad
		// gateway»), у прочих кодов её текст уже с заглавной («Bad Request»):
		// подпись «HTTP 502 Bad Gateway» читается одинаково.
		if status < 500 {
			return "HTTP " + strconv.Itoa(status) + " " + name
		}
		return "HTTP " + strconv.Itoa(status) + " " + titleWords(name)
	}
}

// titleWords — каждое слово с заглавной: «bad gateway» → «Bad Gateway».
func titleWords(text string) string {
	words := strings.Fields(text)
	for i, word := range words {
		words[i] = strings.ToUpper(word[:1]) + word[1:]
	}
	return strings.Join(words, " ")
}

// joinLabel — обозначение и тело через двоеточие; тело уже с двоеточием —
// через точку, чтобы «HTTP 502: Bad Gateway: …» не выглядело опечаткой.
func joinLabel(label, detail string) string {
	if label == "" {
		return detail
	}
	if strings.Contains(detail, ":") {
		return label + ". " + detail
	}
	return label + ": " + detail
}

// oneLine — текст одной строкой: переводы строк и повторный пробел — в пробел.
func oneLine(text string) string {
	return strings.Join(strings.Fields(text), " ")
}

// modelNamed — имя модели из тела ответа; пусто — не нашлось.
//
// Сначала поле JSON (error.model или model), затем первое слово после «model »
// в тексте: whisper-large-v3-turbo, groq/whisper-large-v3, gpt-4o-transcribe.
// Служебные слова фразы отсекаются: имя модели начинается со строчной буквы
// или цифры, а «is» и «The» — не модели.
func modelNamed(body []byte) string {
	var payload struct {
		Model string `json:"model"`
		Error struct {
			Model string `json:"model"`
		} `json:"error"`
	}
	if jsonUnmarshal(body, &payload) == nil {
		if name := cleanModel(payload.Error.Model); name != "" {
			return name
		}
		if name := cleanModel(payload.Model); name != "" {
			return name
		}
	}
	said := string(body)
	lower := strings.ToLower(said)
	// «model qwen-large-v3-turbo» — границы слова по обе стороны: иначе «model»
	// внутри «auto_model x» дало бы хвост «x», а не имя.
	for from := 0; ; {
		rel := strings.Index(lower[from:], "model ")
		if rel < 0 {
			break
		}
		at := from + rel
		from = at + len("model ")
		if at > 0 && modelWordBefore(lower[at-1]) {
			continue
		}
		rest := strings.TrimLeft(said[at+len("model "):], "`\"'")
		end := 0
		for end < len(rest) && isModelChar(rest[end]) {
			end++
		}
		if name := cleanModel(rest[:end]); name != "" {
			return name
		}
	}
	return ""
}

// modelWordBefore — буква или цифра стоит прямо перед словом «model»: значит
// это чужое слово («auto_model»), а не начало фразы о модели.
func modelWordBefore(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_' || c == '-'
}

// isModelChar — что бывает в имени модели: строчные латинские буквы и цифры,
// плюс разделители whisper-large-v3, gpt-4o-transcribe, groq/whisper-large-v3.
func isModelChar(c byte) bool {
	return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ||
		c == '.' || c == '-' || c == '_' || c == '/'
}

// cleanModel — годится ли слово в имя модели.
//
// Начинается со строчной латинской буквы или цифры (whisper-…, gpt-4o-…,
// whisper-large-v3-turbo) — а служебные слова фразы («not», «is», «The») нет.
func cleanModel(name string) string {
	name = strings.TrimSpace(name)
	if name == "" || len(name) > 100 {
		return ""
	}
	first := name[0]
	if (first >= 'a' && first <= 'z') || (first >= '0' && first <= '9') {
		return name
	}
	return ""
}

// modelVerdict — слова для человека по отказу модели.
//
// Наименование есть — называем именно выбранную модель (совет «выберите другую
// модель» без имени бесполезен); нет — говорим о модели вообще. Слова те же,
// что будут у ядра v0.1.2, и то, что они совпадут, сторожит проверка; сейчас
// они здесь, потому что выпущенное ядро такого кода не знает. Прокси не
// предлагается: из этой сети ничего не изменится.
func modelVerdict(name string) core.Verdict {
	reason := "модель недоступна для этого ключа"
	if name != "" {
		reason = "модель " + name + " недоступна для этого ключа"
	}
	return core.Verdict{
		Code:   modelForbidden,
		Reason: reason,
		Advice: "Выберите другую модель из списка провайдера.",
	}
}

// modelForbidden — код ядра для «модель недоступна ключу».
//
// core.Code, а не строка: значение обязано совпасть с тем, что выпустит
// v0.1.2 (core.CodeModelForbidden), и совпадение сторожит проверка
// TestModelForbiddenСовпадаетСКодомКита.
const modelForbidden core.Code = "model_forbidden"

// jsonUnmarshal — разбор JSON одним местом файла: и списка моделей, и тела
// отказа про модель.
func jsonUnmarshal(raw []byte, into any) error { return json.Unmarshal(raw, into) }
