# Portal

[English](../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [繁體香港](README.zh-HK.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md)

빌드 진행 상황이나 회의 자료를 작은 창으로 띄우세요. 화면이 크게 바뀌면 접어 둔 미러가 펼쳐집니다.

![Portal](library.png)

## [다운로드](https://github.com/AresNing/Portal/releases/latest) · Apple Silicon · macOS 14+

arm64 ZIP과 SHA256SUMS를 내려받고 같은 폴더에서 아래 명령을 실행하세요. 검증 후 압축을 풀고 응용 프로그램 폴더로 옮기세요.

```sh
shasum -a 256 -c SHA256SUMS
```

임시 서명된 미리보기 버전으로 Apple 공증을 받지 않아 실행이 차단될 수 있습니다. 시스템 설정에서 화면 기록을 허용하고 안내에 따라 다시 시작하세요.

## Portal

- **⌃⌥P** 원하는 디스플레이에서 한 창 안의 영역을 드래그하고 Return으로 확정하거나 Esc로 취소합니다.
- **⌃⌥A** 미러 검색, 그룹 관리 및 그룹 전체 표시.
- **⌃⌥,** 설정에서 단축키를 변경하거나 초기화합니다. 앱 안에서는 ⌘,도 가능합니다.

눈 아이콘을 누르고 미러를 접으세요. 큰 변화가 약 350밀리초 지속되면 한 번 알립니다. 다시 누르면 감시를 재개합니다. 오른쪽 아래를 드래그해 크기를 조절합니다.

**개발 버전은 로컬 메모리에서만 처리하며 녹음하거나 업로드하지 않습니다. 숨겨도 모니터링이 계속되며 정지하면 취소됩니다. 같은 창의 캡처를 공유하고 일반 사용이 끝나면 1초 후 중지를 요청합니다. 포인터를 올리면 미리보기가 시작될 수 있습니다. 탭을 바꿔도 같은 창을 따르며 오른쪽 클릭으로 다시 연결할 수 있습니다. 종료하면 미러와 그룹이 사라집니다.**

[Build & CI](RELEASING.md) · [Issues](https://github.com/AresNing/Portal/issues)
