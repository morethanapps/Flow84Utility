# Flow84 Utility

[Download the macOS app (Apple silicon)](https://github.com/morethanapps/Flow84Utility/releases/latest) · Choose the arm64 ZIP under Assets.

**0.1.0 Beta 12 · Apple silicon · macOS 15+ · Korean UI**

An unofficial utility for the original Lofree Flow84 (OE915 v2.52). It changes two timer values in a verified firmware image. Select a preset or choose **사용자 지정…** to enter 10–240 whole minutes in one-minute steps. The default is 60 minutes. A custom value of 10 restores stock. All targets assume a 3,200 Hz clock. Actual Bluetooth sleep timing is unverified.

**This build can write to a real keyboard.** Review the binary diff and run the offline simulation first. Device metadata cannot prove what firmware is installed. The app cannot back up firmware or settings. An interrupted or incompatible update can leave the keyboard unusable, even over USB. No automatic recovery is provided.

[한국어 사용법](README.ko.md) · [Recovery limits](RECOVERY.md) · [Technical notes](FIRMWARE_ANALYSIS.md)

## Review without a keyboard

1. Open **… → 기기 정보 및 펌웨어**. Choose a local stock BIN or select **GitHub에서 순정 파일 받기**. No firmware is bundled. The app requests the [pinned third-party copy](https://github.com/vsydorenko91/lofree-flow-via/tree/a9b3cd0a00b0bbc483e2f589208400f941828653/stock) over HTTPS and validates its size, header, version, checksums and SHA-256. The upstream file may become unavailable.
2. Choose a duration. **바이너리 비교** shows all changes. **BIN 파일 저장** exports to a new file.
3. Open **… → 진단 → 펌웨어 분석** for a simulation. It never sends USB reports.

## Experimental USB installation

The current timer is based on a successful installation during this USB connection. After reconnecting or restarting, the app shows the last successful installation on this Mac separately. That record may belong to another keyboard. The app cannot read the timer from the device.

If **권한 허용** appears, allow Flow84 Utility under System Settings → Privacy & Security → Input Monitoring, then reopen the app. Only one matching keyboard in normal USB mode is accepted. **패치 적용** asks for confirmation, downloads the original if needed, validates the output, runs a simulation and transfers it. Keep power and USB connected. The app checks for normal mode on the same port after transfer. This does not verify flash contents or sleep behavior. Choosing 10 minutes offers **순정 복원**, a full stock rewrite under the same constraints.

The integrated installer and restore path have not been tested on hardware. The review binary is ad hoc signed and has no Apple notarization.

## Build and test

Open the shared Flow84Utility scheme in Xcode. The project is generated from project.yml with XcodeGen. Only tests need the external stock fixture and Python 3. Run from the repository root in a fresh checkout.

```sh
xcodebuild -project Flow84Utility.xcodeproj -scheme Flow84Utility -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DD -configuration Release build
git clone https://github.com/vsydorenko91/lofree-flow-via.git Reference/lofree-flow-via
git -C Reference/lofree-flow-via checkout --detach a9b3cd0a00b0bbc483e2f589208400f941828653
xcodebuild -project Flow84Utility.xcodeproj -scheme Flow84Utility -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DD test
```

## Credits

Independent project with no Lofree affiliation. [MIT](LICENSE) for original code. Protocol work based on lofree-flow-via by vsydorenko91 ([MIT notice](Flow84Utility/Resources/THIRD_PARTY_LICENSE.txt)). Lofree firmware is excluded from both licenses. Do not redistribute stock or modified images without permission.
