# GhostDesk

Mac에서 다른 일을 하면서 Codex와 Claude Code가 임시 가상 화면에서 앱을 시험할 수 있게 해 주는 실험용 플러그인입니다.

**같은 macOS 로그인 세션을 사용합니다.** 앱이 스스로 앞으로 나오거나 대화상자가 실제 화면에 잠시 나타날 수 있습니다. 시험용 문서와 계정만 사용하세요. 화면 캡처는 요청한 AI 클라이언트로 전달됩니다.

## 준비

- 활성 화면 1개, 잠금 해제된 Mac, Node.js 22.13 이상, Xcode Command Line Tools가 필요합니다.
- 처음 실행할 때 macOS 보조 프로그램을 로컬에서 컴파일합니다. 호스트에 손쉬운 사용과 화면 기록 권한이 있는지 doctor로 확인하세요.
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
