# HDMI ARC Surround

I wanted to play PC games with real 5.1 surround sound while keeping the PC connected directly to the TV for video. My AV receiver supports HDMI ARC, but Windows exposes only stereo PCM through the TV.

Using VB-CABLE and [Virtual AC3 Encoder](https://github.com/strepto42/virtual-ac3-encoder), I was able to send six-channel audio as Dolby Digital through the TV to the receiver, without changing the HDMI connections.

This project aims to simplify installation and configuration of that setup on Windows 11 x64, with Windows 10 22H2 x64 compatibility as a target.

**Status:** in development. Clean installation and automatic 5.1 format/channel configuration have been tested on one Windows 11 x64 system; no public binary release yet. Windows 10 has not been physically tested. Compatibility depends on the HDMI/ARC audio path.

[🇷🇺 Русский](README.md) · [License](LICENSE) · [Third-party notices](THIRD_PARTY_NOTICES.md)

The project's own code is licensed under GPL-3.0-only. Third-party components retain their respective licenses.

## Installation (local test package)

Extract the complete ZIP into a dedicated folder where you want to use it. Run `Install.bat`, choose a language, and follow the prompts. No second installation folder is created. `Configure.bat` reconfigures, `Start.bat` opens the tray application, and `Uninstall.bat` removes project files. A public binary release is not available yet.

After setup, `Start.bat` opens the tray application with the encoder stopped by default. Start/stop/exit from the tray menu. Windows startup and automatic encoder startup are independent, both off by default. Settings are stored in `config.json`; audio endpoints are revalidated on the next encoder start. Select Stop and exit before reconfiguration or removal. Windows output selection remains manual.

### Check speaker configuration

Before the playback trial, open `mmsys.cpl` → Playback → selected regular VB-CABLE input → Configure. Check 5.1, center, subwoofer and rear pair. On the next page, check the full-range speakers: to pass the full frequency range through the virtual cable when the AV receiver handles bass management, select both front and surround groups. Complete the wizard manually if needed. The program does not change full-range settings automatically or configure the receiver's physical speakers. Then test all six channels. [Windows property documentation](https://learn.microsoft.com/en-us/windows/win32/coreaudio/pkey-audioendpoint-fullrangespeakers).
