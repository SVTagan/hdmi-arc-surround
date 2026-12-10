# HDMI ARC Surround — User guide

[README](../README.en.md) · [<img src="../assets/flag-ru.svg" width="24" height="16" alt=""> Русский](USER-GUIDE.ru.md)

## Contents

1. [How it works](#1-how-it-works)
2. [Requirements and compatibility](#2-requirements-and-compatibility)
3. [Hardware preparation](#3-hardware-preparation)
4. [Installation](#4-installation)
5. [Audio endpoint configuration](#5-audio-endpoint-configuration)
6. [Multichannel playback test](#6-multichannel-playback-test)
7. [Operation](#7-operation)
8. [Automatic startup](#8-automatic-startup)
9. [Configuration file](#9-configuration-file)
10. [Reconfiguration](#10-reconfiguration)
11. [Logging and diagnostics](#11-logging-and-diagnostics)
12. [Troubleshooting](#12-troubleshooting)
13. [Removal](#13-removal)
14. [Updating and relocation](#14-updating-and-relocation)
15. [Local package build](#15-local-package-build)
16. [Security and limitations](#16-security-and-limitations)
17. [Feedback](#17-feedback)

---

## 1. How it works

HDMI ARC Surround is intended to transmit 5.1 multichannel audio over HDMI in configurations where Windows cannot directly output multichannel PCM to the television.

Two third-party components are used:

- **VB-CABLE** — a virtual audio device that receives a multichannel PCM stream.
- **Virtual AC3 Encoder** — an application that captures the VB-CABLE stream, encodes it to AC3 and transmits the result to the selected physical audio output.

HDMI ARC Surround provides installation, configuration, verification and control of these components.

This arrangement requires no changes to screen resolution, refresh rate, HDR mode or video output configuration.

Encoding takes place in real time. Stereo sources are not artificially converted into discrete 5.1 sources.

## 2. Requirements and compatibility

### Software

- Windows 11 x64.
- Windows PowerShell 5.1 x64.
- .NET Framework.
- A working graphics card audio driver.
- Permission to install a signed third-party audio driver.

Windows 10 22H2 x64 is considered potentially compatible, but has not been physically tested.

PowerShell 7 is not the supported execution environment. No additional runtimes, Python, Node.js, WSL or third-party package managers are required.

### Hardware

- A PC with HDMI audio output.
- A television capable of transmitting Dolby Digital through ARC or another compatible interface.
- An AV receiver or other audio system capable of decoding AC3 5.1.
- The corresponding HDMI connections.

HDMI ARC support alone does not guarantee Dolby Digital passthrough from external HDMI inputs on the television.

### Component versions

| Component | Version |
|---|---|
| VB-CABLE | Pack46 |
| VB-CABLE driver | 3.5.2.0 |
| Virtual AC3 Encoder | 0.1.5, Windows x64 |

Other component versions are not considered interchangeable. Checksums and validated parameters are tied to the specified versions.

## 3. Hardware preparation

Recommended connection topology:

```text
PC → television HDMI input
Television → HDMI ARC → AV receiver
```

Before installation and configuration:

- Turn on the television and AV receiver.
- Activate the HDMI input connected to the PC.
- Enable HDMI ARC on the television and receiver.
- Set the television's digital audio output to Dolby Digital or audio passthrough if Windows confirms 48 kHz AC3 support in the selected mode. On some televisions, Bypass does not expose this support.
- Verify that the receiver can accept Dolby Digital.

Setting names depend on the manufacturer and model.

The television must be available as an active audio endpoint in Windows. The corresponding HDMI audio endpoint may be absent when its video output is disabled.

## 4. Installation

### 4.1. Application location

Extract the complete ZIP package into a dedicated directory on a local fixed drive, for example:

```text
D:\Applications\HDMI-ARC-Surround\
```

The directory must be readable and writable by the current user.

Do not use:

- the root of a drive;
- directories containing unrelated user files;
- network directories or removable drives;
- symbolic links or junctions;
- directories whose contents can be modified by other untrusted users.

The full installation path must contain printable ASCII characters only; spaces are allowed. Cyrillic and other non-ASCII characters in the installation path are not supported.

Installation takes place in situ. The extracted directory is the permanent application directory.

The public ZIP package contains the original VB-CABLE Pack46, but not Virtual AC3 Encoder or its libraries. Before installation, obtain the original `virtual-ac3-encoder-0.1.5-win64.zip` from the [upstream release page](https://github.com/strepto42/virtual-ac3-encoder/releases/tag/v0.1.5) and place it unextracted in the `vendor` directory of the extracted package. Installation then requires no internet connection.

Do not extract the encoder archive or download a different version. If the package was assembled locally as described in section 15 and the archive is already in `vendor`, no additional download is required.

### 4.2. Initial installation

Run `Install.bat` as a regular user, without selecting “Run as administrator”.

Select the interface language and confirm installation in the displayed directory.

The installer checks for VB-CABLE and the state of the associated audio devices.

Possible scenarios:

| State | Action |
|---|---|
| VB-CABLE absent | Offer to install the driver |
| A healthy instance detected | Skip reinstallation |
| Remnants of a previous installation detected | Block installation until the state is clarified |
| State cannot be reliably determined | Block installation |

Confirm the UAC prompt if driver installation is required.

The installation archive is verified using SHA-256. The expected Authenticode signatures are also checked.

VB-CABLE is installed using the original vendor installer in silent mode.

VB-CABLE is developed by VB-Audio Software and distributed as Donationware. If you find the driver useful, you can support its developer.

Official website: https://www.vb-cable.com/

### 4.3. Restart

If a new VB-CABLE instance has been installed, finish the installer session and restart Windows.

After restarting, run `Configure.bat` from the application directory.

No forced restart is performed.

A restart is generally unnecessary when a healthy driver is already installed.

### 4.4. Audio output changes after driver installation

Windows may automatically assign VB-CABLE as the default playback device after installation.

If audio is absent, select the previous physical output in the Windows sound menu until HDMI ARC Surround configuration is complete.

This switch may be performed by Windows or the driver installer. HDMI ARC Surround does not automatically change the system default audio output.

## 5. Audio endpoint configuration

### 5.1. Endpoint roles

The following audio endpoints are available in Windows after VB-CABLE installation:

| Endpoint | Purpose |
|---|---|
| `CABLE Input` | Virtual playback endpoint |
| `CABLE Output` | Virtual recording endpoint |
| `CABLE In 16ch` | Additional multichannel endpoint not used by this project |
| HDMI audio endpoint | Physical output for AC3 transmission |

Names may differ depending on Windows configuration or user changes.

HDMI ARC Surround uses the regular `CABLE Input`, not `CABLE In 16ch`.

### 5.2. Automatic selection

During configuration, the application identifies VB-CABLE endpoints, checks their state and detects active physical audio outputs supporting AC3 at 48 kHz.

Endpoints are selected automatically where identification is unambiguous.

Manual selection is offered when several suitable options exist. A renamed regular VB-CABLE input may require explicit confirmation.

If the endpoint role cannot be identified confidently, cancel configuration.

Do not rename `CABLE In 16ch`. After renaming VB-CABLE or HDMI endpoints, run `Configure.bat` again.

### 5.3. Automatic configuration

The application checks the current configuration of the selected VB-CABLE endpoints.

The following changes are proposed when necessary:

- Playback format configuration.
- Speaker layout configuration.
- Recording format configuration.

Target configuration:

| Parameter | Playback | Recording |
|---|---|---|
| Channels | 6 | 6 |
| Sample rate | 48000 Hz | 48000 Hz |
| Device format bit depth | 24-bit | 24-bit |
| Layout | 5.1 | Six-channel PCM |

Close applications using VB-CABLE before confirming changes.

Automatic configuration affects only the selected VB-CABLE endpoints. Physical audio endpoint settings are not modified.

Some operations use undocumented Windows interfaces. An error may leave the configuration partially applied. Automatic rollback is not implemented.

### 5.4. Manual configuration

If automatic configuration cannot be verified or manual inspection is required, open the standard Windows Sound control panel:

```text
mmsys.cpl
```

**Playback endpoint:**

1. Open the Playback tab.
2. Select the regular `CABLE Input`.
3. Open the speaker configuration wizard.
4. Select the 5.1 layout with the rear speaker pair.
5. Enable the center speaker, subwoofer and rear speaker pair.
6. Check the full-range speaker settings.
7. Complete the wizard.
8. In endpoint properties, verify the format: 6 channels, 24-bit, 48000 Hz.

When bass management is performed by the AV receiver, enable both full-range speaker groups (front and surround) for the virtual endpoint. This allows the full frequency range to pass through without unwanted bass redistribution by Windows.

This recommendation applies to the virtual audio endpoint, not the physical speakers.

**Recording endpoint:**

1. Open the Recording tab.
2. Open the properties of `CABLE Output`.
3. Open the Advanced tab.
4. Select 6 channels, 24-bit, 48000 Hz.
5. Apply the settings.

Use the actual endpoint names if they have been renamed.

After completing manual configuration, repeat the verification in the installer.

Do not change the physical HDMI audio endpoint to six-channel PCM. The encoder transmits an already encoded AC3 signal to that endpoint.

### 5.5. Recording access

Windows may restrict application access to virtual recording endpoints through microphone privacy settings.

During configuration, WASAPI initialization is tested for the selected `CABLE Output`. The audio stream is not started or recorded at this stage.

If access is denied, open:

**Windows Settings → Privacy & security → Microphone.**

Check:

- microphone access;
- application access;
- desktop application access.

Change permissions only when necessary, taking into account that they may apply to other applications.

Do not bypass restrictions imposed by a system administrator.

Successful WASAPI initialization is a preliminary check. Actual capture is verified when the encoder starts.

## 6. Multichannel playback test

After configuration, the application offers a 60-second encoder trial.

Check the speaker configuration according to section 5.4 before starting the trial.

During the trial:

1. Open `mmsys.cpl`.
2. Open the Playback tab.
3. Select the regular VB-CABLE input.
4. Open the speaker configuration wizard.
5. Run the channel test.

Verify correct playback of every channel:

- Front Left.
- Front Right.
- Center.
- LFE (low-frequency effects).
- Surround Left (rear left).
- Surround Right (rear right).

Verify that the AV receiver is receiving Dolby Digital if the hardware provides such an indication.

Successful startup of the encoder process alone does not establish correct playback of all channels.

After the trial, confirm the result only if all six channels played correctly.

If the result is negative, check the hardware configuration and run `Configure.bat` again.

After successful configuration, the selected endpoints are saved in `config.json` and a windowed launcher is created in the application directory.

## 7. Operation

### 7.1. Launching the application

Run `Start.bat` or the `HDMI ARC Surround.exe` launcher created during configuration.

The application appears in the Windows system tray without a permanently open terminal window.

The encoder does not start automatically by default.

Launching the application again within the same user session does not create a second instance.

### 7.2. Application states

| Indicator | State |
|---|---|
| Gray waveform | Encoder stopped |
| Animated amber waveform | Encoder starting |
| Green waveform | Encoder startup confirmed |
| Static amber waveform | Startup or state not confirmed |

The current state is also displayed in the context menu and tooltip.

A green indicator confirms encoder startup, not the presence of an audio signal at the receiver.

### 7.3. Context menu

Open the menu by right-clicking the tray icon.

| Item | Purpose |
|---|---|
| Start | Start the encoder and audio capture |
| Stop | Stop the encoder without closing the application |
| Start with Windows | Launch the application at Windows sign-in |
| Start encoder automatically | Start the encoder when the application opens |
| Settings | Open `config.json` |
| Log | Open the encoder log |
| Check for updates | Check for and install an update on demand |
| Stop and close | Stop the encoder and exit the application |

The menu follows the Windows system color scheme.

### 7.4. Games and applications

To transmit audio through HDMI ARC Surround:

1. Turn on the television and AV receiver.
2. Activate the HDMI connection.
3. Start the encoder.
4. Wait for startup confirmation.
5. Select the regular `CABLE Input` in the Windows audio output menu.
6. Select 5.1 in the game or application when the corresponding setting is available.

Some applications may need to be restarted after changing the audio endpoint.

Do not select `CABLE In 16ch` instead of the regular input.

### 7.5. Returning to normal audio

Stop the encoder through the context menu and select the required physical Windows audio endpoint.

When the encoder is stopped, audio routed to VB-CABLE is not transmitted to HDMI.

### 7.6. Exclusive mode

While the encoder is running, the selected HDMI audio output is held in WASAPI Exclusive mode.

Other applications may be unable to use this output concurrently.

Stop the encoder to release the HDMI audio output.

Normal shutdown does not forcibly terminate the process. If graceful shutdown cannot be confirmed, the application may offer to forcibly terminate only its own encoder process.

## 8. Automatic startup

Two independent settings are available:

| Start with Windows | Start encoder automatically | Behavior |
|---|---|---|
| Off | Off | Manual application and encoder startup |
| On | Off | Application launches at Windows sign-in; encoder remains stopped |
| Off | On | Encoder starts when the application is opened manually |
| On | On | Application and encoder start at Windows sign-in |

Both settings are disabled by default.

Application startup is implemented through a shortcut in the current user's Startup folder.

To inspect the folder, open:

```text
shell:startup
```

Startup status is also available in Windows Task Manager.

Automatic encoder startup is not linked to the launch of specific games or third-party applications.

If the television or HDMI audio endpoint is unavailable at the time of automatic startup, the encoder may fail to start.

No automatic retry is performed.

## 9. Configuration file

Settings are stored in:

```text
config.json
```

The file is created after successful configuration.

### 9.1. Structure

| Parameter | Purpose |
|---|---|
| `version` | Configuration schema version |
| `language` | Interface language |
| `audio.render` | Virtual playback endpoint |
| `audio.capture` | Virtual recording endpoint |
| `audio.output` | Physical AC3 output |
| `runtime.start_with_windows` | Application startup with Windows |
| `runtime.start_encoder` | Automatic encoder startup |
| `runtime.logging` | Log retention |

Each audio endpoint is represented by its identifier (`id`) and name (`name`).

### 9.2. Runtime settings

Initial values of the `runtime` section (configuration fragment):

```json
"runtime": {
  "start_with_windows": false,
  "start_encoder": false,
  "logging": true
}
```

Allowed values are the JSON booleans `true` and `false`.

Allowed `language` values:

- `ru` — Russian;
- `en` — English.

### 9.3. Manual editing

Close the application completely before editing its configuration.

Do not modify the JSON structure or add arbitrary parameters.

Changes to audio endpoints and log retention are considered at the next encoder startup. Apply manual language and startup setting changes by closing and reopening the application.

Prefer `Configure.bat` for selecting another endpoint rather than editing endpoint identifiers manually.

### 9.4. Encoder configuration

The file:

```text
runtime\encoder\hdmi-arc-surround.conf
```

is generated automatically.

Main parameters:

```ini
bitrate=640000
safe=1536
loopback=0
out_spdif=0
upmix=off
```

Manual editing of this file is not part of normal operation. At subsequent startup, the configuration is validated and generated from the selected endpoints.

Do not replace individual encoder executables or libraries with other versions.

## 10. Reconfiguration

Reconfiguration may be required after:

- changing the television, receiver or HDMI connection;
- replacing an audio driver;
- renaming audio endpoints;
- changing VB-CABLE settings;
- failure to start the encoder with saved settings.

To reconfigure:

1. Select “Stop and close” in the system tray.
2. Turn on the required hardware.
3. Run `Configure.bat`.
4. Perform verification and configuration.
5. Confirm correct playback of all channels.

User runtime preferences are retained when a valid `config.json` exists.

A healthy VB-CABLE driver is not reinstalled.

## 11. Logging and diagnostics

### 11.1. Encoder log

The log is available from the context menu or directly at:

```text
runtime\encoder.log
```

Example of normal startup (abridged output):

```text
virtual-ac3-encoder 0.1.5
Loaded config: hdmi-arc-surround.conf
[WasapiCapture] capture: 6 ch, 48000 Hz, 32-bit float, mask=0x0
[WasapiPassthrough] AC3 format accepted
[WasapiPassthrough] exclusive buffer = 1536 frames
Running. Press Ctrl+C to stop.
```

The expected graceful shutdown message is:

```text
Stopping...
```

WASAPI's 32-bit floating-point mix format is not an error when the endpoint device format is configured as 24-bit.

The log is overwritten at each encoder startup.

With `runtime.logging=false`, a temporary log is still used to verify startup but is removed after normal shutdown. The temporary file may remain after an abnormal termination.

### 11.2. Installer messages

| Prefix | Meaning |
|---|---|
| `[INFO]` | Information |
| `[OK]` | Successful operation |
| `[WARN]` | Warning or additional action required |
| `[ERROR]` | Operation failed |

A warning does not always indicate a fault. For example, a restart requirement after driver installation is expected.

### 11.3. Diagnostic tools

The `tools` directory contains separate diagnostic scripts.

Run the commands in Windows PowerShell 5.1 from the application directory.

**Check VB-CABLE devices:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Inspect-VbCable.ps1"
```

**Check devices and the Driver Store:**

Run as administrator only from a trusted application directory.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Inspect-VbCablePackage.ps1"
```

**Inspect audio endpoints and AC3 support:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Inspect-AudioEndpoints.ps1"
```

**Diagnostic endpoint selection:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Select-AudioEndpoints.ps1" -Language en
```

**Verify the original VB-CABLE archive without installing it:**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Install-VbCable.ps1" -Language en -VerifyPackageOnly
```

Diagnostic scripts are not substitutes for the normal `Install.bat` and `Configure.bat` entry points.

The `-ExecutionPolicy Bypass` argument applies to the individual PowerShell process. It does not change the persistent execution policy.

## 12. Troubleshooting

### 12.1. No HDMI output supporting AC3 detected

Possible causes:

- the television is off;
- the HDMI video output is inactive;
- the television or driver does not expose AC3 support;
- the HDMI connection is incorrectly configured.

Check hardware status and the availability of the HDMI audio endpoint in Windows.

Run `Inspect-AudioEndpoints.ps1` if necessary.

The presence of an ordinary stereo HDMI audio output does not establish AC3 support.

If the saved HDMI output is active but `Ac3At48k` is `Unsupported`, check the television's digital audio output. In particular, change Bypass to Dolby Digital if Bypass does not expose AC3 support. Retry starting the encoder. Reconfiguration is not required if the audio endpoints have not changed.

### 12.2. Encoder running but no sound

Check:

- whether the regular `CABLE Input` is selected in Windows;
- whether the application routes audio to that endpoint;
- whether the correct television HDMI input is active;
- ARC configuration;
- whether the receiver accepts Dolby Digital;
- the log for errors.

### 12.3. Only two channels working

Check:

- the virtual playback endpoint's 5.1 layout;
- the six-channel recording format;
- center, subwoofer and rear speaker settings;
- the game's audio settings;
- the format actually received by the receiver.

Do not use stereo music or ordinary stereo video as the only source for testing 5.1.

### 12.4. Incorrect bass reproduction

Check full-range settings on the virtual endpoint, subwoofer settings and AV receiver bass management.

Do not change physical speaker settings without taking their characteristics into account.

### 12.5. Capture access denied

Check Windows microphone privacy settings according to section 5.5.

Close applications holding the selected virtual recording endpoint in exclusive mode.

### 12.6. HDMI audio output busy

Close applications using the selected HDMI audio output in exclusive mode.

If another instance of Virtual AC3 Encoder is running, stop it normally.

Start the encoder again.

### 12.7. Existing or incompletely removed driver detected

Run `Inspect-VbCablePackage.ps1` as administrator.

Do not repeatedly reinstall the driver while its state is uncertain.

If remnants of an earlier installation are present, use the standard VB-CABLE removal mechanism and inspect the Driver Store after restarting.

### 12.8. Archive checksum mismatch

Verify that the original, unmodified archive of the required version is being used.

Do not repack the archive, replace individual libraries or disable integrity checks.

### 12.9. Corrupted config.json

1. Close the application.
2. Move the corrupted file outside the application directory, retaining it for diagnosis.
3. Run `Configure.bat` to create a new configuration.
4. Check startup settings after reopening the application.

A newly created configuration uses the default runtime preferences.

### 12.10. Tray icon missing

Check the Windows hidden icons area.

Verify that initial configuration completed successfully and that `HDMI ARC Surround.exe` exists.

Run `Configure.bat` again if necessary.

### 12.11. Encoder stopped working after television disconnection

Restore the HDMI connection, check endpoint availability, stop the encoder and start it again.

If the endpoint identifier has changed, reconfigure the application.

Automatic recovery following hardware disconnection is not implemented.

## 13. Removal

### 13.1. Application removal

1. Select a regular physical Windows audio endpoint.
2. Disable application and encoder automatic startup.
3. Select “Stop and close”.
4. Run `Uninstall.bat` as a regular user.
5. Confirm removal of application files.
6. Choose whether VB-CABLE should also be removed.

On normal completion, the application directory is moved to the Windows Recycle Bin. The associated Startup shortcut is removed.

### 13.2. Keeping VB-CABLE

If the driver is used by other applications or HDMI ARC Surround will be installed again, decline VB-CABLE removal.

Only HDMI ARC Surround files are removed.

The system's VB-CABLE configuration is not automatically restored.

### 13.3. Removing VB-CABLE

If driver removal is confirmed:

1. Confirm the UAC prompt.
2. Select `Remove Driver` in the original VB-Audio installer.
3. Wait for driver removal to complete.
4. Wait for `Uninstall.bat` to finish.
5. Restart Windows if required by the uninstaller.

Do not restart the system before the uninstaller has finished.

If the driver state cannot be confirmed after removal or the operation fails, application files are retained.

### 13.4. Driver Store remnants

The driver package may remain in the Driver Store after normal VB-CABLE removal.

When a restart is required after removal, the uninstaller saves the following file to the desktop:

```text
HDMI-ARC-VB-CABLE-cleanup-XXXXXXXX.txt
```

The file contains instructions for checking the residual package after restarting.

Manual Driver Store package removal is permitted only after confirming:

- the absence of associated registered MEDIA devices, including non-present devices;
- the absence of bindings to the INF being removed;
- that the provider, class, version and hardware identifier match the expected package.

Expected characteristics:

| Parameter | Value |
|---|---|
| Provider | VB-Audio Software |
| Class | MEDIA |
| Version | 3.5.2.0 |
| Hardware ID | VBAudioVACWDM |

Windows assigns the `oemXX.inf` name, which may differ between systems.

Use the standard `pnputil /delete-driver` command with the confirmed package name.

Do not use `/force` or `/uninstall` when cleaning up a residual package.

Stop if associated devices, multiple candidates, diagnostic errors or uncertainty are present.

Do not delete files directly from the system Driver Store directory.

### 13.5. Unrelated files

The uninstaller checks the application directory and may refuse removal if unknown files or links are detected.

In that case, retain personal data outside the application directory and determine the cause of the refusal.

Do not disable uninstaller safeguards.

## 14. Updating and relocation

### 14.1. Updating from the tray

Available starting with 0.1.2 for installations from official immutable releases with an update manifest. Starting with 0.1.3, the tray menu header shows the installed version, and update errors include a localized explanation and original technical details.

1. Select “Check for updates”.
2. Review the installed and available versions, file counts and download size. Pre-releases are included.
3. Confirm the update. The encoder can continue running during the check and download.
4. After downloading, the application gracefully stops the encoder, exits, applies verified files and reports the result.
5. Close the success dialog. The application restarts; encoder startup follows the saved preference.

No PowerShell commands, driver reinstallation or administrator credentials are required. Configuration, language, startup preferences and third-party components are retained. The log is retained during update shutdown; normal log replacement still applies at subsequent encoder startup.

Checks are on demand only, without background network polling. The updater uses official GitHub releases, their manifests, SHA-256 and files pinned to a specific commit. Incompatibility, local modifications or download errors may block updating. Do not bypass checks or manually replace files. Third-party component version changes require a separate procedure.

### 14.2. Recovery

If an update is interrupted and recovery is required, close all application instances and run `Recover-Update.bat` without elevation. Recovery requires no network connection. Do not manually delete `.update-transaction` or its backups. If recovery fails, retain the directory and report the error through Issues. Do not attempt to run partially replaced application files.

### 14.3. Upgrading legacy versions and relocation

Versions 0.1.0 and 0.1.1 do not support this mechanism. Disable automatic startup in the old version, close it, retain necessary data outside the application directory, and install the new version normally into a separate directory. A healthy VB-CABLE driver does not need reinstallation. Do not extract the new package over the old one.

When relocating, remember that the Startup shortcut uses an absolute path. Disable automatic startup, close the application, and install and configure it in the new supported directory.

## 15. Local package build

This section is intended for users obtaining project source code directly from the repository.

GitHub's source archive is not a ready-to-use installation package and contains no third-party binaries. The builder is located in the source repository and is not included in the assembled package.

### 15.1. Preparation

Obtain the project source from the [repository](https://github.com/SVTagan/hdmi-arc-surround).

Create a `vendor` directory in the project root.

Obtain the original archives:

- [VB-CABLE Pack46](https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip);
- [Virtual AC3 Encoder 0.1.5](https://github.com/strepto42/virtual-ac3-encoder/releases/tag/v0.1.5).

Place the archives in the directory without extracting or modifying them:

```text
HDMI-ARC-Surround\
├── src\
├── tools\
├── locales\
└── vendor\
    ├── VBCABLE_Driver_Pack46.zip
    └── virtual-ac3-encoder-0.1.5-win64.zip
```

### 15.2. Build

Run the following command from the project root:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\tools\Build-LocalPackage.ps1" -OutputPath "$env:USERPROFILE\Desktop\HDMI-ARC-Surround.zip"
```

The output file must not already exist.

The builder verifies the original archives, assembles the package from an explicit file list and prints the SHA-256 of the resulting ZIP.

CI tests and experimental development tools are not included in the user package.

Extract the resulting package into a dedicated directory and proceed with installation according to section 4.

Building a package for local use does not grant permission to publicly redistribute third-party components.

The public ZIP package contains the original VB-CABLE Pack46, but not Virtual AC3 Encoder or its libraries. Before installation, obtain the original `virtual-ac3-encoder-0.1.5-win64.zip` from the [upstream release page](https://github.com/strepto42/virtual-ac3-encoder/releases/tag/v0.1.5) and place it unextracted in the `vendor` directory of the extracted package. Installation then requires no internet connection.

## 16. Security and limitations

### Integrity checks

The project performs:

- SHA-256 verification of original archives;
- verification of the expected VB-CABLE Authenticode signatures;
- verification of encoder files before startup;
- configuration structure validation;
- validation of audio endpoint identifiers and state.

Integrity checks detect components that do not match the expected versions, but do not guarantee the absence of vulnerabilities in third-party software.

### Elevation

The application is intended to run with regular user privileges.

Elevation is used for audio driver operations and corresponding diagnostic procedures.

Use only trusted copies of the project. Do not grant administrative privileges to unknown or modified scripts. Do not enter administrator credentials to run an untrusted package from a directory writable by other users.

### Privacy

The application does not implement its own telemetry, log uploads or transmission of audio streams to external servers.

Audio processing takes place locally.

No mandatory internet connection is required for normal installation of the assembled package or operation.

### Implementation limitations

- No separate system service is installed.
- Game startup monitoring is not implemented.
- Automatic encoder restart after an error is not implemented.
- The system default audio output is not changed automatically.
- Automatic rollback of partially applied settings is not implemented.
- Full-range speaker configuration remains manual.
- Fixed versions of third-party components are used.

Compatibility with different hardware configurations and future Windows updates is not guaranteed.

### Disclaimer of warranty and limitation of liability

HDMI ARC Surround is intended for personal, non-commercial use at home.

The project does not implement its own AC3 codec. Audio encoding is performed by third-party software distributed under its own license terms.

HDMI ARC Surround is not affiliated with, certified by or endorsed by Dolby Laboratories. References to Dolby Digital are solely for describing technical compatibility.

The application is provided as is, without warranty. Use, driver installation and changes to system settings are at the user's own risk. To the extent permitted by applicable law, the author is not liable for equipment damage, data loss, system malfunction or other losses arising from use of the application. See sections 15–17 of the [GPLv3](https://www.gnu.org/licenses/gpl-3.0.html).

## 17. Feedback

Report problems through the repository's [Issues](https://github.com/SVTagan/hdmi-arc-surround/issues) section.

Include the following information where applicable:

- Windows version and build;
- HDMI ARC Surround version (or commit identifier);
- graphics card model;
- television and AV receiver models;
- connection topology;
- the stage at which the error occurred;
- steps to reproduce the error;
- installer output or encoder log;
- diagnostic script output when needed.

Remove personal information unrelated to the problem before publishing diagnostic data.

### References

- [VB-CABLE — official website](https://vb-audio.com/Cable/)
- [Virtual AC3 Encoder](https://github.com/strepto42/virtual-ac3-encoder)
- [Microsoft — microphone permissions](https://support.microsoft.com/en-us/windows/privacy/turn-on-app-permissions-for-your-microphone-in-windows)
- [Microsoft — startup applications](https://support.microsoft.com/en-us/windows/experience/startup-boot/configure-startup-applications-in-windows)
- [Microsoft — bass management](https://learn.microsoft.com/en-us/windows-hardware/drivers/audio/bass-management)
- [Microsoft — PnPUtil syntax](https://learn.microsoft.com/en-us/windows-hardware/drivers/devtest/pnputil-command-syntax)
