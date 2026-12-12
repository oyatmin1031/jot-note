# Jot Note

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 5.10+](https://img.shields.io/badge/Swift-5.10%2B-F05138?logo=swift&logoColor=white)
![AppKit](https://img.shields.io/badge/UI-AppKit-0071E3)
![Markdown](https://img.shields.io/badge/Notes-Markdown-4A5568?logo=markdown&logoColor=white)

어디서든 `Cmd+J`로 불러 바로 적는 macOS 메뉴 막대 Markdown 메모 앱이다.

메모는 사용자가 고른 폴더에 일반 `.md` 파일로 저장된다. 별도 데이터베이스가 없으므로 Obsidian, VS Code, Git과 같은 폴더를 함께 쓸 수 있다.

## 주요 기능

- **빠른 메모**: 단축키로 패널을 열고, `Esc`를 누르거나 바깥을 클릭하면 숨긴다. 핀을 켜면 다른 앱 위에 계속 떠 있다.
- **자동 저장**: 쓰는 즉시 저장하고, 앱을 다시 열면 쓰던 노트를 이어서 보여 준다. 빈 노트는 파일로 남기지 않는다.
- **라이브 프리뷰**: 편집 중인 부분은 Markdown 원문으로, 나머지는 서식이 적용된 모습으로 보여 준다. 체크박스, 표, 각주, 이미지, 코드 블록, LaTeX 수식을 지원한다.
- **이미지 붙여넣기**: 붙여넣거나 끌어다 놓은 이미지를 노트 폴더의 `assets/`에 저장하고 링크를 넣는다.
- **노트 창**: 여러 노트를 각각 별도 창으로 열 수 있다.
- **한글 입력**: 글자를 조합하는 동안에는 화면 서식이나 파일 이름을 바꾸지 않는다.
- **화면 설정**: 테마 3종(시스템, Catppuccin Mocha, Flexoki Light), 본문과 코드 글꼴, 비활성 창의 투명도를 고를 수 있다.

## 설치

macOS 14 이상과 Swift 5.10 이상(Xcode)이 필요하다. 저장소 폴더에서 앱을 빌드한다.

```bash
scripts/package-app.sh
```

만들어진 `dist/JotNote.app`을 응용 프로그램 폴더로 옮기고 실행한다. 이미 설치했다면 먼저 Jot Note를 종료해야 한다.

```bash
rm -rf /Applications/JotNote.app && ditto dist/JotNote.app /Applications/JotNote.app && open /Applications/JotNote.app
```

Dock에는 나타나지 않고 메뉴 막대에 아이콘이 생긴다. 메모는 기본으로 `~/Documents/JotNote`에 저장되며, 설정(`Cmd+,`)에서 폴더를 바꿀 수 있다. 폴더를 바꿔도 기존 메모는 옮기지 않는다.

## 단축키

`Cmd+J`는 어느 앱에서나 작동하며, 설정에서 바꿀 수 있다. 나머지는 Jot Note 창에서 작동한다.

### 노트와 창

| 단축키 | 동작 |
|---|---|
| `Cmd+J` | 패널 열기 / 숨기기 |
| `Cmd+N` | 새 노트 (노트 창에서는 새 노트 창) |
| `Cmd+Shift+N` | 새 노트 창 |
| `Cmd+O` | 노트 열기 |
| `Cmd+Shift+O` | 노트 폴더 열기 |
| `Cmd+Shift+D` | 패널의 노트를 별도 창으로 분리 |
| `Cmd+Shift+P` | 핀 켜기 / 끄기 |
| `Cmd+W` | 노트 닫기 (파일은 남고, 패널은 다음에 빈 노트로 열림) |
| `Esc` | 패널 숨기기 (쓰던 노트 유지) |
| `Cmd++` / `Cmd+-` / `Cmd+0` | 글자 크게 / 작게 / 기본 크기 |
| `Cmd+,` | 설정 |

### 편집

| 단축키 | 동작 |
|---|---|
| `Cmd+B` / `Cmd+I` | 굵게 / 기울임 |
| `Cmd+Shift+X` / `Cmd+E` | 취소선 / 인라인 코드 |
| `Cmd+K` | 링크 (클립보드에 URL이 있으면 주소까지 채움) |
| `Cmd+Enter` | 현재 줄의 체크박스 켜기 / 끄기 |
| `Tab` / `Shift+Tab` | 목록 들여쓰기 / 내어쓰기 |
| `Cmd+F` | 노트 안에서 찾기 |
| `Cmd+G` / `Cmd+Shift+G` | 다음 / 이전 찾기 |
| `Cmd+R` | 헤더 목록에서 골라 이동 (입력하면 검색) |
| `Cmd+Z` / `Cmd+Shift+Z` | 실행 취소 / 다시 실행 |

## 노트 제목

노트 제목은 곧 파일 이름이다.

- 새 노트는 `Untitled 날짜 시간`으로 시작한다.
- 맨 앞에 H1(`# 제목`)을 쓰면 **한 번만** 제목으로 가져온다. 이후 H1을 고쳐도 파일 이름은 그대로다.
- 제목을 바꾸려면 창 위쪽의 제목을 더블클릭한다. 파일 이름도 함께 바뀐다.

## 개발

```bash
swift test
```

| 경로 | 내용 |
|---|---|
| `Sources/JotNoteCore` | 편집기, 저장, 창, 설정 등 핵심 코드 |
| `Sources/JotNoteApp` | 앱 시작과 메뉴 막대 |
| `Tests/JotNoteCoreTests` | 테스트 |
| [`GLOSSARY.md`](GLOSSARY.md) | 용어 정의 |
| [`docs/adr`](docs/adr) | 설계 결정 기록 |

## 오픈 소스 고지

자동 업데이트에 [Sparkle](https://github.com/sparkle-project/Sparkle)을, 테마에 [Catppuccin](https://github.com/catppuccin/catppuccin)과 [Flexoki](https://github.com/kepano/flexoki)의 색상을 사용한다. 라이선스 전문은 [`THIRD_PARTY_LICENSES.txt`](THIRD_PARTY_LICENSES.txt)에 있다.
