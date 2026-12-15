# Agent Meter

Mac에서 Codex와 Claude Code가 오늘 사용한 토큰을 보여 주는 SwiftUI 앱입니다. 메뉴 막대에서 두 에이전트의 합계와 7일 추이를 확인하고, 데스크톱에는 원하는 크기의 카드나 WidgetKit 위젯을 놓을 수 있습니다.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Docs/cards-dark.png">
  <img src="Docs/cards-light.png" alt="오늘 사용량, 에이전트별 토큰, 주간 차트와 한도 초기화 시각을 보여 주는 Agent Meter의 세 가지 크기와 단색 예시">
</picture>

위 화면은 합성 데이터로 렌더링한 예시입니다. 파란색은 Codex, 주황색은 Claude Code를 나타냅니다.

## 시작하기

macOS 26 이상이 필요합니다. 소스 빌드에는 macOS 26 SDK를 포함한 Xcode 26 이상과 Swift 6이 필요합니다. 외부 런타임과 API 키는 필요하지 않습니다.

1. 이 저장소를 내려받고 프로젝트 디렉터리에서 다음 명령을 실행합니다.

   ```sh
   ./Scripts/build.sh
   open ".build/Release/Build/Products/Release/Agent Meter.app"
   ```

2. 메뉴 막대의 막대그래프를 클릭합니다. 처음에는 로컬 기록의 양에 따라 집계에 시간이 걸릴 수 있습니다. 매일 사용하려면 빌드한 앱을 응용 프로그램 폴더에 복사한 뒤 그곳에서 실행합니다.
3. **데스크톱 카드**는 앱이 실행 중이면 바로 나타납니다. 드래그해서 이동하고 두 번 클릭해 상세 보기를 엽니다. 메뉴 막대에서 카드 크기를 바꾸거나 끌 수 있습니다.
4. **시스템 위젯**은 데스크톱을 보조 클릭한 뒤 **위젯 편집**에서 **Agent Meter**를 찾아 추가합니다. 위젯을 클릭하면 앱이 열립니다. 데스크톱 카드와 시스템 위젯을 따로 사용할 수 있습니다.

프로젝트 파일을 포함하므로 Xcode에서 `AgentMeter.xcodeproj`를 열어도 됩니다. 배포용 인증서나 공증을 포함하지 않는 로컬 서명 빌드입니다. 다운로드한 앱의 실행이나 위젯 등록이 macOS에서 제한될 수 있습니다. 그 경우 위의 소스 빌드를 사용하세요.

## 화면 읽기

- **소형**은 오늘의 합계와 에이전트별 비중을 보여 줍니다.
- **중형**은 최근 7일 합계와 일별 차트, Codex 계정 한도 사용률을 더합니다.
- **대형**은 초기화 예정 시각과 요일별 사용량을 함께 보여 줍니다.
- **메뉴 막대**에서 오늘과 7일을 전환하거나 차트의 특정 날짜를 선택할 수 있습니다. 각 수치에 포인터를 올리면 축약 전 토큰 수를 확인할 수 있습니다. 설정에서 메뉴 막대 숫자를 감출 수 있습니다.

데스크톱 카드는 SwiftUI의 [Liquid Glass](https://developer.apple.com/documentation/swiftui/applying-liquid-glass-to-custom-views)를 사용합니다. 투명도 줄이기를 켜면 불투명한 배경을 사용합니다. 시스템 위젯은 [WidgetKit의 색상 및 투명 모드](https://developer.apple.com/documentation/widgetkit/optimizing-your-widget-for-accented-rendering-mode-and-liquid-glass)를 따릅니다.

## 집계 범위

이 Mac의 현지 자정부터 오늘까지, 그리고 오늘을 포함한 최근 7일을 집계합니다. 로컬 로그에서 확인한 토큰 수와 제공자가 계정 전체에 대해 보고한 한도 사용률은 기준이 다릅니다.

| 제공자 | 로컬 기록 | 집계 방식 |
| --- | --- | --- |
| Codex | `~/.codex/sessions`, `~/.codex/archived_sessions` | `token_count`의 최근 호출량을 사용하고 반복된 누적 기록을 제외합니다. 캐시 읽기는 입력에, 추론 토큰은 출력에 이미 포함돼 있습니다. |
| Claude Code | `~/.claude/projects` | 같은 응답 ID를 한 번만 집계합니다. 입력, 캐시 쓰기, 캐시 읽기와 출력을 합산합니다. |

- 입력 내역에서는 캐시 읽기를 분리하고 캐시 쓰기를 입력에 포함합니다. 토큰 합계는 청구액을 의미하지 않습니다.
- Codex 기록에 유효한 5시간 또는 주간 한도가 있을 때만 사용률과 초기화 시각을 표시합니다. 기간이 지나면 해당 한도를 숨깁니다. 한도 정보가 없는 경우에는 캐시 읽기 또는 출력 토큰을 표시합니다. Claude Code의 계정 한도는 추정하지 않습니다.
- 앱 실행 환경의 `CODEX_HOME`과 `CLAUDE_CONFIG_DIR`이 절대경로라면 해당 디렉터리를 사용합니다. 여러 계정이 같은 경로를 사용하면 토큰은 합산되고 한도는 기간별 최신 관측값입니다.
- 로그가 삭제되거나 다른 기기에서 작업했거나 기록 형식이 바뀌면 표시량에 차이가 생길 수 있습니다. 아직 줄바꿈으로 끝나지 않은 기록은 쓰기가 끝난 뒤 반영됩니다. 8 MiB를 넘는 사용량 행은 건너뛰고 일부 누락으로 표시합니다.
- 메뉴 막대 앱은 약 1분마다 변경된 기록을 확인합니다. 시스템 위젯은 앱이 저장한 값을 읽고 [macOS가 정한 일정](https://developer.apple.com/documentation/widgetkit/keeping-a-widget-up-to-date)에 따라 갱신합니다. 앱을 종료하면 새 집계가 멈춥니다.

## 데이터와 권한

앱은 로컬 JSONL 파일을 읽기 위해 샌드박스 밖에서 실행됩니다. 대화와 도구 결과가 들어 있는 파일을 읽으므로 신뢰하는 빌드만 실행하세요. 계정 로그인, API 호출, 서버 전송, 백그라운드 서비스 설치는 없습니다. 중복을 구분하는 식별자는 메모리에서만 사용합니다.

위젯에는 토큰 집계, 한도 수치, 시각, 제공자와 누락 상태만 공유합니다. 파일은 `~/Library/Application Support/dev.agentmeter.mac/summary-v1.json`에 저장하고 폴더와 파일 권한은 각각 `0700`과 `0600`으로 제한합니다. 위젯 확장은 샌드박스에서 이 파일 하나에 대해 읽기 전용 예외를 사용합니다. 공유 화면에 사용량이 보일 수 있으므로 필요에 따라 카드를 끄고 메뉴 막대 숫자를 숨기세요.

## 개발과 확인

```sh
swift test
./Scripts/build.sh
```

테스트는 임시 디렉터리의 합성 기록을 사용합니다. 프로젝트 구성을 바꿀 때만 XcodeGen으로 `project.yml`에서 프로젝트를 재생성합니다. 앱 아이콘은 `swift Scripts/Icon.swift`로 생성합니다.

공개 전에는 `python3 Scripts/check-public.py`로 Git 인덱스 전체를 확인하세요. 이 검사는 흔한 비밀값과 개인 경로를 찾는 보조 도구입니다. 파일 목록, 이미지 내용과 메타데이터, 커밋 작성자, 배포할 실행 파일도 별도로 확인해야 합니다.
