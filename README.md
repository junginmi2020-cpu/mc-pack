# mc-pack

친구용: `play.bat` 하나만 받아서 실행하면 모드가 자동으로 깔리고 게임이 켜집니다.

## 서버 (호스팅)

`server/server.jar` 를 호스팅 서버 폴더에 올리고, 시작 파일을 `server.jar` 로 바꿔서 켭니다.
켤 때마다 이 저장소의 `pack.json` 을 보고 서버용 모드와 설정을 맞춘 뒤 Fabric 서버를 켭니다.
자바 25가 필요합니다. 처음 켠 뒤 `eula.txt` 의 `eula=false` 를 `eula=true` 로 직접 바꿔야 합니다.

시작 파일을 바꿀 수 없는 호스팅이면 PC에서 `java -jar server.jar --prepare-only` 를 실행해
`mods`, `config` 폴더를 만든 뒤 압축해서 올립니다.
