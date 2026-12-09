# История изменений / Changelog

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
