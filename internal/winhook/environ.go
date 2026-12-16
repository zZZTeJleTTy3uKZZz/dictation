package winhook

import (
	"os"
	"strings"
)

// environ — окружение процесса без собственных GOOS/GOARCH/CGO_ENABLED: иначе
// при запуске проверки под linux go list ответил бы за linux.
func environ() []string {
	var made []string
	for _, one := range os.Environ() {
		name, _, _ := strings.Cut(one, "=")
		switch name {
		case "GOOS", "GOARCH", "CGO_ENABLED":
			continue
		}
		made = append(made, one)
	}
	return made
}

// openFile — os.Open отдельной функцией: так проверке легко подменить.
var openFile = os.Open
