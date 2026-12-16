package dictsegment

import (
	"strings"
	"unicode"
)

// Известные выдумки whisper — и почему они живут здесь.
//
// Whisper обучен на субтитрах, и на тишине или шуме он не молчит, а досказывает
// то, чем кончаются записи: «Продолжение следует...», титры авторов субтитров,
// «Спасибо за просмотр». На эмуляторе телефона (Atlas #8550) тишина в микрофоне
// вернулась словом «Продолжение следует...» и легла в поле. У человека это
// выглядит обманом: он молчал, а текст есть.
//
// ПОЧЕМУ СВОЙ СПИСОК, А НЕ СЛОВАРЬ КИТА. У кита (`speech.Builtin()`) словарь
// шире и мягче: «субтитры сделал …» там — НАЧАЛО строки, и оно выбрасывается
// вместе с любым хвостом, а «спасибо за просмотр» — условная фраза, которую
// выбрасывают только по числовым признакам неуверенности (у сплошного текста
// ответа их нет). Словарь кита не заменяется и не копируется: на каждый ответ
// он убирает своё (это делается разом — speech.CleanGhosts), а здесь решается
// вопрос ЭТОЙ задачи: не эта ли фраза целиком.
//
// Хвост имени в наш список не попадает нарочно: человек вправе сказать «спасибо
// за просмотр отчёта», и это не выдумка.
//
// Список — в одном месте и только здесь; зовётся перед тем, как текст уйдёт
// человеку: в speech.Set.Text (ядро, окно, телефон) и в сетевом пути диктовки
// (internal/speech). Пакет выбран потому, что диктовка живёт только под Windows,
// а проверки должны идти везде (см. комментарий пакета).
var ghostOfSilence = []string{
	"Продолжение следует",
	"Субтитры сделал DimaTorzok",
	"Субтитры создавал DimaTorzok",
	"Редактор субтитров А.Семкин Корректор А.Егорова",
	"Спасибо за просмотр",
	"Thank you for watching",
	"Thanks for watching",
}

// ghostNormalized — фразы списка в виде сравнения. Считается один раз: список
// на ходу не меняется.
var ghostNormalized = func() map[string]struct{} {
	found := make(map[string]struct{}, len(ghostOfSilence))
	for _, phrase := range ghostOfSilence {
		found[compareForm(phrase)] = struct{}{}
	}
	return found
}()

// compareForm — как текст распознавания сравнивается с фразой списка: нижний
// регистр, знаки — пробелами, лишние пробелы — в один.
//
// Правило взято у кита (`punctuation` в hallucinations.go): его словарь
// сравнивается посчитанным ровно так же, и два разбора одного и того же текста
// не должны расходиться. Числа и подчёркивание у кита остаются словами, и здесь
// тоже: «Спасибо за просмотр 2» — уже не та фраза, и выбрасывать её наобум
// нельзя. Ё и е считаются одной буквой: сервис пишет их как вздумается.
// Регистр — висячий (unicode.ToLower): точка над «İ» и конец слова у «Σ» киту
// не нужны, а на нашей паре языков они не встречаются.
func compareForm(text string) string {
	flat := strings.Map(func(r rune) rune {
		switch {
		case r == 'ё' || r == 'Ё':
			return 'е'
		case unicode.IsLetter(r) || unicode.IsDigit(r) || r == '_' || unicode.IsSpace(r):
			return unicode.ToLower(r)
		}
		return ' '
	}, text)
	return strings.Join(strings.Fields(flat), " ")
}

// WhisperHallucination — текст целиком совпадает с известной выдумкой whisper:
// сравниваем без регистра, знаков препинания и лишних пробелов.
//
// Совпадение целиком, а не вхождение: «Продолжение следует» внутри настоящей
// фразы — это сказанное человеком, и выбрасывать его нельзя. Пустой текст
// выдумкой не считается: у него своя причина («ничего не расслышали»).
func WhisperHallucination(text string) bool {
	if strings.TrimSpace(text) == "" {
		return false
	}
	return onlyGhosts(compareForm(text))
}

// onlyGhosts — the text is made of known inventions only, one or repeated
// («Продолжение следует... Продолжение следует...» came from the emulator's
// silence, #8550). Each step strips a whole phrase from the start; a real word
// anywhere keeps the text.
func onlyGhosts(form string) bool {
	if form == "" {
		return false
	}
	for form != "" {
		stripped := false
		for ghost := range ghostNormalized {
			if form == ghost {
				return true
			}
			if strings.HasPrefix(form, ghost+" ") {
				form = form[len(ghost)+1:]
				stripped = true
				break
			}
		}
		if !stripped {
			return false
		}
	}
	return true
}

// HallucinationPhrases — фразы списка в том виде, в каком они ведутся. Нужны
// проверке и тому, кто покажет список человеку; менять список можно только
// здесь.
func HallucinationPhrases() []string {
	return append([]string(nil), ghostOfSilence...)
}
