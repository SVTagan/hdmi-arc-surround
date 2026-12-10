# <img src="assets/waveform.svg" width="32" height="32" alt=""> HDMI ARC Surround

[<img src="assets/flag-ru.svg" width="24" height="16" alt=""> Русский](README.md)

Discrete multichannel 5.1 audio from a Windows PC to an AV receiver through a television with HDMI ARC.

[Download application](https://github.com/SVTagan/hdmi-arc-surround/releases) · [User guide](docs/USER-GUIDE.en.md)

## Purpose

When a PC is connected directly to a television via HDMI, Windows may identify the television as a stereo PCM device even if the connected AV receiver supports multichannel audio.

HDMI ARC Surround addresses this limitation by capturing multichannel PCM audio, encoding it to AC3 (Dolby Digital) in real time using a third-party encoder, and transmitting it over HDMI.

No changes to the video connection topology are required.

### Connection topology and audio signal path

<p align="center">
  <img src="assets/signal-path.en.svg" width="520" alt="PC: application, VB-CABLE Input, VB-CABLE Output, Virtual AC3 Encoder; HDMI AC3 5.1 to television, HDMI ARC to AV receiver">
</p>

## Features

- Automatic detection and installation of VB-CABLE with user consent.
- Third-party component integrity checks.
- Detection of audio endpoints and compatible AC3 outputs.
- Automatic 5.1 configuration.
- Support for renamed audio endpoints.
- Real-time AC3 encoding.
- Trial playback with channel verification.
- Encoder control through the system tray.
- Light and dark interface themes.
- Application startup with Windows.
- Independent automatic encoder startup.
- JSON configuration.
- Encoder log.
- On-demand application updates from the system tray, preserving settings.
- Russian and English interfaces.
- Offline installation after obtaining the required archives.
- Application removal with optional VB-CABLE removal.

## System requirements

| Component | Requirement |
|---|---|
| Operating system | Windows 11 x64 |
| Windows 10 | 22H2 x64, not physically verified |
| PowerShell | Windows PowerShell 5.1 x64 |
| Runtime | .NET Framework |
| Connection | HDMI, HDMI ARC or a compatible AC3 signal path |
| Audio system | Dolby Digital 5.1 decoding |
| Administrator privileges | Audio driver installation and removal |

AC3 transmission depends on the graphics card, audio driver, television, receiver and hardware configuration. On some televisions, Bypass mode does not expose AC3 support to an external HDMI source. In that case, select Dolby Digital in the television's digital audio output settings.

## Audio parameters

| Parameter | Value |
|---|---|
| Channels | 5.1 |
| Sample rate | 48 kHz |
| Virtual endpoint format | PCM, 24-bit |
| Encoding format | AC3 |
| Bitrate | 640 kbit/s |
| Output mode | WASAPI Exclusive |
| Upmix | Disabled |

The application is not intended to convert stereo audio into artificial surround sound.

## Installation

1. Download `HDMI-ARC-Surround-<version>-win64.zip` from Assets on the [Releases](https://github.com/SVTagan/hdmi-arc-surround/releases) page. Do not use the automatically generated Source code archives for installation.
2. Extract it into a dedicated directory on a local fixed drive. Use ASCII characters only in the full path (spaces are allowed), e.g. `D:\Programs\HDMI ARC Surround`.
3. Download [Virtual AC3 Encoder 0.1.5](https://github.com/strepto42/virtual-ac3-encoder/releases/tag/v0.1.5) and place `virtual-ac3-encoder-0.1.5-win64.zip` unextracted in the `vendor` directory (unless already included in a locally assembled package).
4. Run `Install.bat` without elevation.
5. Select the interface language.
6. Follow the installer instructions.
7. If the driver is installed, restart Windows and resume with `Configure.bat`.
8. Confirm correct playback of all six channels.
9. Run `Start.bat`.

Installation takes place directly in the extracted directory. No additional application copy is created.

The source repository contains no third-party binaries. [Local assembly from source](docs/USER-GUIDE.en.md#15-local-package-build) is also available.

The public ZIP package contains the original VB-CABLE Pack46, but not Virtual AC3 Encoder or its libraries. Once both archives are obtained, installation requires no internet connection.

## Operation

After running `Start.bat`, the application appears in the system tray. The encoder is stopped by default.

To use multichannel audio:

1. Turn on the television and AV receiver.
2. Start the encoder through the application context menu.
3. Select the regular `CABLE Input` as the Windows playback endpoint.

To return to normal audio, stop the encoder and select the required Windows playback endpoint.

The application does not automatically change the system default audio output.

## Controls

| Command | Purpose |
|---|---|
| `Install.bat` | Initial installation |
| `Configure.bat` | Reconfiguration |
| `Start.bat` | Launch application |
| `Uninstall.bat` | Remove application |
| `Recover-Update.bat` | Recover an interrupted update |

Control the running application through its system tray context menu.

![Illustration of the tray menu in dark and light themes](assets/tray-menu.en.svg)

Three main encoder states (startup animation shown schematically):

![Gray — stopped, amber — starting, green — running](assets/encoder-states.en.svg)

See the [user guide](docs/USER-GUIDE.en.md) for detailed instructions.

## Updates

Starting with 0.1.2, select “Check for updates” in the tray menu. The application checks published immutable GitHub releases and displays the version and download size. After confirmation, only required files are downloaded. The encoder stops gracefully, the application updates and restarts. Settings are retained; the driver and third-party encoder are not updated by this mechanism. Encoder startup follows the saved preference.

Versions 0.1.0 and 0.1.1 require a one-time normal installation of the new version into a dedicated directory. Do not extract the package over the old installation. If an update is interrupted, follow the application's instructions and run `Recover-Update.bat` without elevation if needed. See [updating and relocation](docs/USER-GUIDE.en.md#14-updating-and-relocation).

## Limitations

- Automatic configuration uses some undocumented Windows interfaces. Compatibility with future OS updates is not guaranteed.
- The encoder uses the selected HDMI audio output in exclusive mode.
- Automatic recovery following hardware disconnection is not implemented.
- Dolby Atmos, DTS, Dolby TrueHD and 7.1 audio are not supported by this configuration.
- Physical testing has been performed on one Windows 11 x64 system. Operation on other hardware configurations is not guaranteed.

## Feedback

Report issues and hardware compatibility problems through [Issues](https://github.com/SVTagan/hdmi-arc-surround/issues). Include the application and Windows versions, graphics card, television and receiver models, a description of the problem and relevant log excerpts without personal information.

## Third-party components

The project uses:

- [VB-CABLE](https://vb-audio.com/Cable/) — a virtual audio driver by VB-Audio Software.
- [Virtual AC3 Encoder](https://github.com/strepto42/virtual-ac3-encoder) — AC3 encoding and transmission.
- [FFmpeg](https://ffmpeg.org/) — libraries used by Virtual AC3 Encoder.

VB-CABLE is developed by VB-Audio Software and distributed as Donationware. If you find the driver useful, you can support its developer.

Official website: https://www.vb-cable.com/

HDMI ARC Surround is an independent integration project and does not represent the developers of these components.

## Changelog

[CHANGELOG.md](CHANGELOG.md)

## License

HDMI ARC Surround source code is licensed under the [GNU General Public License v3.0 only](LICENSE).

Third-party components retain their respective license terms.

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for additional information.

### Disclaimer of warranty and limitation of liability

HDMI ARC Surround is intended for personal, non-commercial use at home.

The project does not implement its own AC3 codec. Audio encoding is performed by third-party software distributed under its own license terms.

HDMI ARC Surround is not affiliated with, certified by or endorsed by Dolby Laboratories. References to Dolby Digital are solely for describing technical compatibility.

The application is provided as is, without warranty. Use, driver installation and changes to system settings are at the user's own risk. To the extent permitted by applicable law, the author is not liable for equipment damage, data loss, system malfunction or other losses arising from use of the application. See sections 15–17 of the [GPLv3](https://www.gnu.org/licenses/gpl-3.0.html).
