# История изменений / Changelog

## 0.1.3 — 2026-12-10

- Понятные сообщения об ошибках обновления RU/EN с исходными техническими сведениями и уточнением причин конфликтов.
- Установленная версия в заголовке меню трея.
- «Остановить и закрыть» вместо «Остановить и выйти».
- Публикация через идентификатор черновика с ограниченным повтором чтения и обязательной проверкой файлов.

### Fixes (English)

- Localized update error explanations with original technical details and specific file-conflict reasons.
- Installed version in the tray menu header.
- “Stop and close” replaces “Stop and exit”.
- Release publication by draft ID, bounded read retries and mandatory asset verification.

---

## 0.1.2 — 2026-12-10

### Возможности и исправления

- Ручная проверка и установка обновлений через меню трея; загрузка только необходимых файлов, автоматический перезапуск приложения.
- Проверка неизменяемых релизов GitHub, манифестов, SHA-256 и совместимости.
- Транзакционная замена файлов, резервные копии, откат и автономное восстановление.
- Сохранение конфигурации и сторонних компонентов; отказ при конфликтах локальных файлов.
- Явное ограничение пути установки символами ASCII (пробелы допустимы).
- Исправления предварительной проверки запуска энкодера и уточнение сообщений после 0.1.1.

Для перехода с 0.1.0/0.1.1 требуется обычная установка. Версии VB-CABLE и Virtual AC3 Encoder не изменены.

### Features and fixes (English)

- On-demand tray updates, changed-file downloads and application restart.
- Immutable GitHub release, manifest, SHA-256 and compatibility verification.
- Transactional file replacement, backups, rollback and offline recovery.
- Retained configuration and third-party components; refusal on local file conflicts.
- Explicit ASCII-only installation paths (spaces allowed).
- Encoder preflight refinements since 0.1.1.

A normal installation is required when upgrading from 0.1.0/0.1.1. VB-CABLE and Virtual AC3 Encoder versions remain unchanged.

---

## 0.1.1 — 2026-12-09

### Исправления

- Устранено повторное появление окон предупреждения при отказе предварительной проверки запуска энкодера. Состояние приложения восстанавливается до отображения предупреждения.
- Разделены сообщения о недоступном HDMI-аудиовыходе, неподдерживаемом формате AC3 и неопределённом результате проверки. Для активного выхода без поддержки AC3 предложено проверить цифровой аудиовыход телевизора.
- Уточнена документация RU/EN о режимах Dolby Digital и Bypass.

Проверки совместимости, аудиотракт, настройки и версии сторонних компонентов не изменены.

### Fixes (English)

- Prevent repeated warning dialogs when encoder preflight fails. Restore application state before showing the warning.
- Distinguish an unavailable HDMI endpoint, unsupported AC3 format and an inconclusive format probe. Guide users to check the television's digital audio output if an active endpoint does not expose AC3 support.
- Clarify Dolby Digital and Bypass modes in both documentation languages.

Compatibility checks, audio path, settings and third-party component versions remain unchanged.

---

## 0.1.0 — 2026-12-08

Первый публичный предварительный релиз.

### Возможности

- Настройка передачи дискретного звука 5.1 с Windows через HDMI, телевизор и HDMI ARC на AV-ресивер. Кодирование AC3 в реальном времени, 48 кГц, 640 кбит/с, без upmix.
- Обнаружение VB-CABLE и аудиоустройств, проверка совместимости выхода AC3, установка отсутствующего драйвера с подтверждением пользователя.
- Автоматическая настройка форматов и конфигурации 5.1 с ручным выбором устройств и предусмотренным ручным завершением настройки.
- Управление энкодером через системный трей: запуск, остановка, журнал, настройки, светлая и тёмная темы.
- Независимая автозагрузка приложения и автоматический запуск энкодера; по умолчанию отключены.
- Установка на месте распаковки, повторная настройка и удаление приложения с отдельным выбором удаления VB-CABLE.
- Русский и английский языки интерфейса и документации.

### Поставка и проверки

- Публичный ZIP включает оригинальный VB-CABLE Pack46. Virtual AC3 Encoder 0.1.5 и его библиотеки пользователь получает отдельно.
- Проверка SHA-256 исходных архивов и предусмотренных подписей драйвера.
- Сборка публичного ZIP по явному перечню файлов с проверкой состава итогового архива.
- Исходный код проекта — GPL-3.0-only; сторонние компоненты сохраняют собственные условия лицензирования.

### Ограничения

- Физические испытания проведены на одной системе Windows 11 x64. Windows 10 22H2 x64 — целевая совместимость, физически не подтверждённая.
- Совместимость зависит от оборудования, аудиодрайвера и способности телевизора передавать AC3.
- Автоматическое переключение системного аудиовыхода, восстановление после отключения оборудования, 7.1, DTS и Dolby Atmos не предусмотрены.
- Автоматическая настройка использует в том числе недокументированные интерфейсы Windows.

---

## 0.1.0 — 2026-12-08 (English)

First public pre-release.

### Features

- Discrete 5.1 audio from Windows through HDMI, a television and HDMI ARC to an AV receiver. Real-time AC3 encoding at 48 kHz and 640 kbps, without upmix.
- VB-CABLE and audio endpoint detection, AC3 output compatibility checks, and consent-based installation of the missing driver.
- Automatic format and 5.1 configuration, with manual endpoint selection and manual configuration fallback.
- System tray encoder controls: start, stop, log, settings, light and dark themes.
- Independent application and encoder startup options, both disabled by default.
- In-place installation, reconfiguration and application removal, with optional VB-CABLE removal.
- Russian and English interfaces and documentation.

### Distribution and verification

- The public ZIP includes the original VB-CABLE Pack46. Virtual AC3 Encoder 0.1.5 and its libraries are obtained separately by the user.
- SHA-256 checks for original archives and verification of expected driver signatures.
- Public ZIP assembly from an explicit file list and validation of final archive contents.
- Project source code is GPL-3.0-only; third-party components retain their own license terms.

### Limitations

- Physically tested on one Windows 11 x64 system. Windows 10 22H2 x64 is a compatibility target, not physically verified.
- Compatibility depends on hardware, the audio driver and the television's AC3 passthrough capabilities.
- Automatic system output switching, recovery after hardware disconnection, 7.1, DTS and Dolby Atmos are not provided.
- Automatic configuration uses some undocumented Windows interfaces.
