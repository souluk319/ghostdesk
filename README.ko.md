# GhostDesk

Mac에서 다른 일을 하면서 Codex와 Claude Code가 임시 가상 화면에서 앱을 시험할 수 있게 해 주는 실험용 플러그인입니다.

**같은 macOS 로그인 세션을 사용합니다.** 앱이 스스로 앞으로 나오거나 대화상자가 실제 화면에 잠시 나타날 수 있습니다. 시험용 문서와 계정만 사용하세요. 화면 캡처는 요청한 AI 클라이언트로 전달됩니다.

## 준비

- 활성 화면 1개, 잠금 해제된 Mac, Node.js 22.13 이상, Xcode Command Line Tools가 필요합니다.
- 처음 실행할 때 macOS 보조 프로그램을 로컬에서 컴파일합니다. 호스트에 손쉬운 사용과 화면 기록 권한이 있는지 doctor로 확인하세요. 데스크톱 대상이 거절될 이유는 desktopBlockers에 나옵니다.
- Apple Silicon의 macOS 26.7.4에서 시험했습니다. 비공개 API를 사용해 OS 업데이트 후 동작이 달라질 수 있습니다.

## 설치

Codex CLI에서 다음 명령을 실행하고 Codex를 다시 시작하세요. 기본 ~/.codex 설치 경로를 사용합니다.

```sh
codex plugin marketplace add souluk319/ghostdesk --ref main
codex plugin add ghostdesk@ghostdesk-tools
codex mcp list
```

Claude Code는 다음 명령을 실행한 뒤 신뢰하는 작업 폴더에서 다시 열고 /mcp를 확인하세요.

```sh
claude plugin marketplace add souluk319/ghostdesk
claude plugin install ghostdesk@ghostdesk-tools
claude mcp list
```

## 실제 마우스와 키보드 지키기

GhostDesk 도구는 전역 입력을 보내지 않습니다. 실제 포인터를 움직이는 것은 AI 클라이언트의 computer use나 System Events 스크립트입니다. GhostDesk가 작업을 거절하면 클라이언트가 그쪽으로 넘어가기 쉽습니다. Claude Code 플러그인에는 이를 막는 가드 훅이 들어 있습니다.

- 프롬프트에 GhostDesk나 고스트데스크를 언급하거나, ghostdesk 스킬이 로드되거나, GhostDesk 도구가 한 번이라도 호출되면 그 대화에 가드가 걸립니다. 켜지거나 꺼질 때 한 줄 알림이 표시됩니다. 서브에이전트에도 적용됩니다.
- 가드가 걸린 동안 `computer-use` 도구 호출은 모두 거부됩니다. cliclick, pyautogui, pynput, System Events 키 입력과 클릭을 부르는 Bash 명령도 거부됩니다. Bash 검사는 완벽하지 않습니다. 파일로 저장한 스크립트는 걸러내지 못합니다.
- 그 대화에서 풀려면 메시지를 `ghostdesk guard off` 또는 `고스트데스크 가드 해제`로 시작하세요. GhostDesk를 다시 언급하면 다시 걸립니다. 훅을 아예 끄려면 ~/.config/ghostdesk/config.json에 `"guard": false`를 추가하세요.
- 훅은 Claude Code 플러그인으로 설치했을 때만 동작합니다. Codex와 직접 MCP 설정에는 서버 안내문과 거절 메시지의 경고만 전달됩니다. 강제력은 없습니다.

그래도 Claude가 포인터를 가져가면 /mcp에서 ghostdesk 서버가 연결됐는지 확인하고 doctor의 desktopBlockers를 보세요. GhostDesk는 아래에 적힌 대상만 다룹니다. 로그인된 브라우저 창, 이미 실행 중인 앱, 네이티브 앱 키보드 입력은 지원하지 않습니다.

## 브라우저에서 작업하기

맥의 응용 프로그램 폴더 또는 사용자 응용 프로그램 폴더에 Iris.app, Iris Lens.app, Google Chrome.app 중 하나가 있어야 합니다. 업데이트한 플러그인을 불러온 뒤 이렇게 요청하세요.

> GhostDesk로 doctor를 확인하고 iris를 시작해. 파이썬 공식 문서 https://docs.python.org/3/ 를 열고 화면을 확인해. 새 탭에 튜토리얼을 열어 살펴본 뒤 처음 탭으로 돌아와 캡처를 보여 줘. 끝나면 반드시 stop 해.

Chrome은 chrome으로 시작합니다. 개인 창과 로그인은 그대로 두고 새 임시 프로필로 웹페이지를 엽니다. 화면은 1280×800이며 브라우저 툴바, 시스템 창은 보이지 않습니다. 브라우저 조작에는 가상 모니터와 화면 기록 권한이 필요하지 않습니다. doctor의 데스크톱 진단에 실패했을 때는 browsers 항목을 확인하세요.

- navigate와 new_tab에는 url을 줍니다. tabs에서 탭별 제목, 출처와 ID를 확인하고 select_tab에 id를 전달합니다. 링크로 열린 새 탭은 직접 선택해야 합니다.
- 드롭다운은 snapshot에서 찾은 x, y로 list_options를 호출하고 같은 좌표와 정확한 label로 select_option을 실행합니다. 단일 선택 목록에서 활성화된 항목만 지원합니다. 조합 중인 글자는 compose로 입력하고 빈 문자열로 취소하거나 type으로 확정합니다. iris_workspace의 view에 home 또는 overview를 지정하면 임시 Iris의 새 탭 또는 전체 공간을 엽니다. select_tab으로 돌아오세요.
- 문서가 열리거나 교체되면 snapshot으로 먼저 확인합니다. 클릭, 텍스트 입력, Enter 등 일부 키, 드래그와 스크롤을 지원합니다. stop으로 종료하면 임시 프로필을 삭제합니다.
- 사이트에는 실제 요청이 전달됩니다. 공개 페이지와 허용된 시험 데이터만 사용하세요. 개인정보, 비밀번호, 임의 파일 전송은 제외합니다. 다운로드를 막으며 사이트에 따라 브라우저 자동화가 제한될 수 있습니다.

## Iris 사이드패널과 로그인 탭 사용하기

**임시 Iris의 사이드패널**은 `start`의 대상으로 `iris`를 선택하고 웹페이지로 이동한 뒤 사용합니다. 다음처럼 요청할 수 있습니다.

> GhostDesk로 Iris에서 파이썬 문서를 열고 iris_panel을 panel로 전환해. snapshot을 찍고 panelMatchesPage가 참이면 질문란에 ‘이 페이지를 요약해 줘’를 입력해. 실행은 누르지 말고 입력된 화면을 보여 줘. page로 돌아와 다시 캡처하고 stop 해.

화면을 전환할 때마다 새로 캡처하세요. 패널은 웹페이지와 크기가 다릅니다. 임시 프로필에서는 평소 쓰는 계정으로 자동 로그인되지 않습니다. AI 실행은 외부 전송이나 구독 사용을 수반할 수 있습니다.

**기존 로그인 탭**은 별도의 `iris_session` 모드입니다. Iris가 실행 중이고 브리지와 내장 MCP가 있어야 합니다. Iris 플러그인에서 탭 번호를 확인하고 사용자가 직접 `~/.config/ghostdesk/config.json`에 아래 항목을 추가하세요. 기존 설정은 유지하고 예시의 번호와 주소를 실제 허용할 탭 하나에 맞추세요. 비밀값이 담긴 주소는 쓰지 마세요.

```json
{"irisSession":{"tab":123,"url":"https://example.org/account","allowClick":false}}
```

- `start`에 `iris_session`을 지정하고 `iris_read`로 읽습니다. Iris가 탭 목록과 주소를 로컬에서 대조합니다. 지정한 문서의 본문과 조작 항목이 AI에 전달됩니다. 쿠키나 비밀번호를 복사하지 않습니다.
- 스크롤은 활성 탭에서만 가능합니다. 다른 탭을 강제로 앞으로 가져오지 않습니다. 클릭은 기본 차단됩니다. 직접 `allowClick`을 true로 바꾼 뒤 새 세션에서 읽은 번호를 `iris_click`의 ref로 전달할 수 있습니다.
- 클릭으로 제출이나 이동이 먼저 일어나고 이후에 주소 변경이 감지될 수 있습니다. 오류가 나도 재시도 전에 결과를 확인하세요. 민감한 문서와 결제·삭제 작업에는 사용하지 마세요.
- 같은 주소라도 새로고침 후에는 다시 연결해야 합니다. `stop`은 기존 브라우저를 닫지 않습니다. 사용이 끝나면 설정에서 irisSession 항목을 제거하세요.

## 처음 써 보기

텍스트 편집기가 닫혀 있는 상태에서 다음과 같이 요청하세요.

> GhostDesk로 doctor를 실행하고 textedit 시험 문서를 열어 줘. 창을 캡처한 뒤 command=true로 첫 줄 일부를 드래그해. 다시 캡처하고 status의 selectionLengths와 비교해 줘. 실패하더라도 마지막에 stop을 호출하고 내 마우스로 대신 클릭하지 마.

다른 네이티브 앱을 시험하려면 직접 ~/.config/ghostdesk/config.json 파일을 만들어 한 앱을 지정하세요. 아래 예에서 fixtures는 시험 미디어만 담긴 폴더의 실제 절대 경로로 바꾸거나 생략하세요.

```json
{
  "nativeApp": "/System/Applications/Calculator.app",
  "fixtures": "/absolute/path/to/test-media"
}
```

- **native**에서 계산기 버튼 7과 8을 press로 누른 뒤 snapshot으로 확인하세요. 이미 실행 중인 앱은 거부합니다. 일반 앱의 설정과 데이터는 공유됩니다.
- **productfilm**은 설치된 ProductFilm의 별도 임시 프로필을 엽니다. drop으로 시험 영상을 가져오고 type, drag, scroll을 사용하세요. choose는 HTML 파일 업로드 요청을 처리합니다. macOS 기본 열기 창은 지원하지 않습니다.
- **stop**은 시험 앱 종료와 가상 화면 해제를 요청합니다. 임시 편집 내용은 버려집니다. 창이 바뀌었거나 종료가 거부되면 앱이 남을 수 있으니 경고를 확인하세요.

일반 네이티브 앱의 모든 조작을 보장하지 않습니다. 앱이 입력을 무시하면 캡처로 확인하고 중단하세요. [도구 목록과 직접 MCP 설정](README.md) · [검증 범위](tests/README.md)
