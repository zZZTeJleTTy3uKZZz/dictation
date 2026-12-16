package winhook

import (
	"bufio"
	"fmt"
	"os/exec"
	"path/filepath"
	"strings"
)

// Program — программа Windows, которая спрашивает ядро настроек.
type Program struct {
	// Path — путь пакета от корня модуля (./cmd/core).
	Path string
	// NeedsAdapter — программа должна связать ядро со службой.
	NeedsAdapter bool
	// HasAdapter — где она это делает (файл и строка), если делает.
	HasAdapter string
	// ImportsLocaldict — localdict есть в графе её сборки.
	ImportsLocaldict bool
}

// Check проверяет, что каждая программа Windows, которая ходит в settingsapi,
// связала его со службой — прямо или через импорт localdict, чей init это
// делает.
func Check(dir string) ([]Program, []string) {
	made, err := programs(dir)
	if err != nil {
		return nil, []string{err.Error()}
	}
	return made, judge(made)
}

// judge — правило проверки, отдельно от сбора: его проверяет сторож сторожа.
func judge(made []Program) []string {
	var problems []string
	for _, one := range made {
		switch {
		case one.NeedsAdapter && one.HasAdapter == "" && !one.ImportsLocaldict:
			problems = append(problems, fmt.Sprintf(
				"%s ходит в settingsapi, но не зовёт localdict.AdaptStartup и не импортирует localdict: "+
					"в этом процессе экраны машины и повтор разбора останутся пустышками", one.Path))
		case !one.NeedsAdapter && one.HasAdapter != "":
			problems = append(problems, fmt.Sprintf(
				"%s зовёт AdaptStartup, но в settingsapi не ходит — лишняя связь", one.Path))
		}
	}
	return problems
}

// programs обходит ./cmd/... и собирает графы их сборки под windows.
func programs(dir string) ([]Program, error) {
	list, err := goList(dir, "-f", `{{.ImportPath}}|{{join .Imports " "}}`, "./cmd/...")
	if err != nil {
		return nil, err
	}
	var made []Program
	for _, line := range list {
		importPath, imports, ok := strings.Cut(line, "|")
		if !ok {
			continue
		}
		set := map[string]bool{}
		for _, one := range strings.Fields(imports) {
			set[one] = true
		}
		path := "./" + strings.TrimPrefix(importPath, modulePath+"/")
		one := Program{
			Path:             path,
			NeedsAdapter:     set["github.com/zZZTeJleTTy3uKZZz/dictation/internal/settingsapi"],
			ImportsLocaldict: set["github.com/zZZTeJleTTy3uKZZz/dictation/internal/localdict"],
		}
		if !one.NeedsAdapter {
			made = append(made, one)
			continue
		}
		found, err := adapterCall(dir, path)
		if err != nil {
			return nil, err
		}
		one.HasAdapter = found
		made = append(made, one)
	}
	return made, nil
}

// adapterCall — где в исходниках пакета зовут AdaptStartup (файл:строка).
func adapterCall(dir, path string) (string, error) {
	files, err := goList(dir, "-f", `{{join .GoFiles " "}}`, path)
	if err != nil {
		return "", err
	}
	for _, line := range files {
		for _, name := range strings.Fields(line) {
			full := filepath.Join(dir, filepath.FromSlash(path), name)
			found, err := scan(full, "localdict.AdaptStartup(")
			if err != nil {
				return "", err
			}
			if found != "" {
				return path + "/" + name + ":" + found, nil
			}
		}
	}
	return "", nil
}

// scan ищет строку в файле и отвечает её номером.
func scan(path, needle string) (string, error) {
	file, err := openFile(path)
	if err != nil {
		return "", err
	}
	defer func() { _ = file.Close() }()
	reader := bufio.NewReader(file)
	for number := 1; ; number++ {
		line, err := reader.ReadString('\n')
		if strings.Contains(line, needle) {
			return fmt.Sprint(number), nil
		}
		if err != nil {
			return "", nil
		}
	}
}

// goList запускает go list от корня модуля с GOOS=windows: граф Windows-сборки
// на любой машине.
func goList(dir string, args ...string) ([]string, error) {
	full := append([]string{"list", "-buildvcs=false"}, args...)
	cmd := exec.Command("go", full...)
	// Каталог — абсолютный: относительный go list понимает как имя пакета,
	// и ошибка выходит невнятной («chdir github.com/...: no such file»).
	cmd.Dir = filepath.Clean(dir)
	cmd.Env = append(environ(), "GOOS=windows", "GOARCH=amd64", "CGO_ENABLED=1")
	var out, errOut strings.Builder
	cmd.Stdout = &out
	cmd.Stderr = &errOut
	err := cmd.Run()
	if err != nil {
		return nil, fmt.Errorf("go list %s: %w: %s", strings.Join(args, " "), err, strings.TrimSpace(errOut.String()))
	}
	var lines []string
	for _, one := range strings.Split(out.String(), "\n") {
		if strings.TrimSpace(one) != "" {
			lines = append(lines, one)
		}
	}
	return lines, nil
}

// modulePath — имя модуля этого репозитория.
const modulePath = "github.com/zZZTeJleTTy3uKZZz/dictation"
