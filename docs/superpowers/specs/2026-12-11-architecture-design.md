# Архитектура приложения: общая модель + чистое ядро

Дата: 2026-12-11 · Статус: утверждён; шаги 0–3 выполнены (план 2026-12-11-core-package), шаги 4–7 — следующий план

## Зачем

Три цели, названные владельцем проекта:

1. **Нормальные тесты** — логика проверяется без железа, окон и запуска приложения, быстро.
2. **Оптимальный подход к состоянию UI.**
3. **Оптимальная граница с железом.**

Что мешает сейчас:

- `Sources/MacFanOverride/Monitor.swift` (774 строки, ~50 полей) — одновременно AppDelegate, поллинг, выбор профиля, буст, триггеры, тренды, алерты, уведомления, Auto-сценарии, подбор «sweet spot», sleep/wake. Его нельзя протестировать без запуска приложения (поэтому есть `SmokeCheck`).
- `AppModel` (`@Observable`, сейчас лежит в `DesignKit.swift`) — пассивный мешок полей: `Monitor` пишет в него ~39 раз через `refreshDetails`, а модель зовёт `Monitor` обратно через 15 замыканий `on…`.
- «Модули» `MacFanOverrideCore`/`MacFanOverrideXPC` — просто папки одного таргета. Core импортирует AppKit, CoreAudio, IOKit, ServiceManagement, а `L()` зависит от `AppPreferences.shared`.
- Тестовый таргет вручную включает исходники (`CoolingCoordinator.swift`, `Presets.swift`, `.c`-файлы…) — каждый новый файл ядра надо не забыть добавить.

Что уже хорошо и остаётся: хелпер (`CoolingEngine` за протоколами `CoolingIO`/`CoolingJournal`, lease, journal, claims), протокол `CoolingChannel` + `FakeChannel` в тестах, чистые `ProfileTriggers`/`FanWatchdog`, Swift Testing.

## Цели, не-цели, анти-цели

**Цели**
- Решения — чистые функции/значения в отдельном модуле, который компилятор не пускает к AppKit.
- Одна `@Observable AppModel` — единственный источник правды для всех экранов, меню-бара и поповера; владеет циклом «показания → решение → применение».
- Железо, XPC, UserDefaults, уведомления, NSWorkspace — только за протоколами (порты) с живыми адаптерами в приложении и фейками в тестах.
- Тесты ядра запускаются `swift test` за секунды.

**Не-цели**
- Не переписываем протокол хелпера и `CoolingEngine`.
- Не меняем UI и поведение для пользователя.
- Не переводим весь проект на SwiftPM: `xcodeproj` остаётся для приложения, хелпера, подписи, `SMAppService` и `.xcstrings`.
- Не переносим C-ридеры (`Sources/SMCKit/*.c`).
- Никаких новых внешних зависимостей.

**Анти-цели** (провал, даже если «работает»)
- Регресс безопасности: любой сбой, сон, выход, потеря данных обязаны возвращать вентиляторы macOS — как сейчас.
- Big-bang переписывание: каждый шаг миграции собирается и проходит тесты.
- Больше церемоний, чем сейчас: ViewModel на каждый экран, Redux-экшены, обёртки ради обёрток.

## Ограничения

- macOS 15+, Swift 6, Swift Testing.
- Работа идёт прямо в `main`, версия 1.0 до публичного релиза.
- Хелпер (`MacFanOverrideHelper`) собирается из `xcodeproj` и уже использует `CoolingXPC.swift` и `ReadFans.c`.

## Подходы

| | Суть | Плюсы | Минусы |
|---|---|---|---|
| **А. VM на экран** | `DashboardVM`, `ScenariosVM`, `EditorVM`, `SettingsVM` поверх общих сервисов | Маленькие изолированные классы | Меню-бар, поповер и окно показывают одни и те же живые данные — каждая VM подписывается и синхронизируется; дублирование |
| **Б. Общая модель + чистое ядро** ✅ | Одна `@Observable AppModel` с методами-намерениями; решения в чистом ядре; железо за портами | Один источник правды, тестируемость, мало кода; так рекомендует Apple для Observation; так устроен alvinmr/macfan | `AppModel` может снова разрастись — лечится выносом решений в ядро |
| В. TCA/Redux | Store/Action/Reducer | Максимальная тестируемость | Много церемоний или внешняя зависимость |

**Выбран Б** (решение владельца). Отдельные VM — только для локального состояния экрана (черновик редактора `EditorDraft` уже такой).

**Упаковка ядра** (решение исполнителя, можно оспорить): локальный SwiftPM-пакет внутри репозитория, подключённый к `xcodeproj`. Полный SwiftPM, как у alvinmr, потребовал бы своего скрипта сборки `.app` с подписью и хелпером — дороже без выигрыша для целей.

## Дизайн

### Слои

```
Packages/MacFanOverrideKit (SwiftPM, только Foundation)
├── CoolingCore      — модели и чистые решения + протоколы-порты
├── CoolingXPC       — контракт app ↔ helper (CoolingXPC.swift)
├── CoolingApp       — AppModel (Foundation + Observation, без AppKit/SwiftUI)
└── Tests/           — CoolingCoreTests, CoolingAppTests: swift test, без запуска приложения

MacFanOverride.app (xcodeproj)
├── App/          AppDelegate (тонкий), сборка зависимостей, SwiftUI-расширения AppModel (accent: Color и т.п.)
├── Adapters/     живые реализации портов: сенсоры (HardwarePoller + C), CoolingClient (XPC),
│                 UserDefaults, UNUserNotifications, NSWorkspace, часы
├── Features/     Dashboard/, Scenarios/, Editor/, Settings/, MenuBar/ (StatusMenu, StatusPopover)
└── DesignSystem/ Tone, компоненты (нынешний DesignKit без AppModel)

MacFanOverrideHelper (xcodeproj) — без изменений, CoolingXPC берёт из пакета
```

Правило зависимостей: `Features → CoolingApp → CoolingCore ← Adapters`.

*Решение исполнителя:* `AppModel` живёт в пакете, а не в app-таргете. Иначе его тесты потребуют hosted-бандл, который запускает настоящее приложение: регистрирует хелпер, начинает поллинг и может забрать вентиляторы на машине разработчика — это против анти-цели о безопасности. Ядро ничего не знает об AppKit/SwiftUI/IOKit/ServiceManagement.

### Порты (протоколы в CoolingCore)

(Язык интерфейса — не порт, см. «Локализация».)

- `CoolingChannel` — уже есть, переезжает в ядро как есть.
- `HelperRegistration` — заменяет прямую зависимость `CoolingCoordinator` от `SMAppService.Status` (своё enum-состояние + register/refresh/openSettings).
- `PreferencesStore` — чтение/запись настроек; `AppPreferences` становится значением + адаптер на UserDefaults.
- `Notifier` — отправка уведомлений и статус разрешения.
- `ActiveAppSource` — последнее активное приложение (для Auto и обучения).
- `Clock` — `now` и `sleep(for:)`; нужен для буста, тюнинга, таймаутов и тестов без реального времени.

Показания (фаны, термо, диск, мощность, нагрев) остаются у `HardwarePoller` в адаптере: он уже умеет интервалы и «протухание». Адаптер передаёт показания в модель вызовами `AppModel.ingest(...)`.

### AppModel

- Переезжает из `DesignKit.swift` в пакетный таргет `CoolingApp`.
- Получает порты в `init`, сам `AppKit` не трогает.
- Входы: `ingest(fans:)`, `ingest(thermals:)`, `ingest(drive:)`, `ingest(power:)`, `ingest(heat:)`, `willSleep()`, `didWake()`, `willTerminate()`.
- Намерения (вместо 15 замыканий `on…`): `select(profile:)`, `toggleBoost()`, `choose(scenario:)`, `save(preset:)`, `delete(preset:)`, `runTune(_:)`, `cancelTune()`, `setLaunchAtLogin(_:)`, `resetLearning()`, `setUp()`.
- После каждого входа — `reconcile()`: спрашивает чистые решения ядра и отдаёт команды `CoolingCoordinator`.
- Вся логика из `Monitor`: `chooseProfile`, `toggleBoost`, `liveTargets`, `chooseScenario`, `checkTriggers`, `recordCPU`/тренд, `checkFans`, `resumeProfileAfterWake`, `runTune` — переезжает сюда, а ветвления — в чистые типы ядра (`ProfileTriggers`, `FanWatchdog` уже есть; добавляются по мере выноса, например расчёт `liveTargets` и тренда).

### CoolingCoordinator

Переезжает в ядро вместе со своими строками (`statusText`, `actionTitle`, `setupTitle`), которые теперь берутся из каталога пакета. Наружу дополнительно отдаёт enum-состояние, чтобы `AppModel` и тесты принимали решения по значению, а не по тексту.

### Локализация (решение владельца: каталог в пакете)

Сейчас тексты собирает `L()` (`AppPreferences.swift`): он берёт `.lproj` выбранного в настройках языка через `AppPreferences.shared.stringsURL` и читает оттуда `Localizable.xcstrings` приложения. Ядро без AppKit так делать не может, поэтому:

- У таргета `CoolingCore` появляется свой `Localizable.xcstrings` (ресурс пакета, `defaultLocalization: "en"`, переводы ru). В него переезжают ключи, которые используются в файлах ядра: `FanReadings`, `Presets`, `Scenarios`, `CoolingCoordinator`, `AppPreferences` и др. Каталог приложения оставляет только ключи UI.
- `AppLanguage` переезжает в ядро. Ядро получает свой `L()`, который делает то же, что нынешний: берёт `.lproj` выбранного языка, только из `Bundle.module`. Механизм выбора `.lproj` (быстрый путь, без переопределения `locale`) один на оба каталога; приложение вызывает его со своим `Bundle.main`.
- Текущий язык ядро хранит в одном потокобезопасном значении (`Mutex`), которое приложение выставляет при старте и при смене языка в настройках; тесты выставляют его явно. *Решение исполнителя:* это глобальное состояние, как и сейчас `AppPreferences.shared`; пробрасывать язык параметром во все типы, формирующие текст глубоко внутри (`FanReadings.note` и т.п.), дороже без выгоды.
- `CoolingXPC` остаётся без текстов: `CoolingIssue.explanation` переезжает расширением в ядро, чтобы хелпер не тащил каталог. `CoolingClient` — адаптер приложения и пользуется каталогом приложения.
- Порядок: каталог пакета создаётся на шаге 1 вместе с переносом файлов, иначе ядро не соберётся без `L()` приложения. Шаг 3 при этом сужается до замены `SMAppService.Status` и enum-состояния координатора.

### Shell

- `Monitor` превращается в `AppDelegate`: жизненный цикл, меню приложения, режим Dock, окна, наблюдатели сна/пробуждения, которые зовут `AppModel.willSleep/didWake`.
- `StatusMenu` и иконка в меню-баре следят за `AppModel` через `withObservationTracking`, а не получают `status.show(...)` от `Monitor`.
- `refreshDetails` с 39 присваиваниями исчезает: модель и есть состояние.

### Тесты

1. **Ядро** (`swift test`): чистые решения — профили, триггеры, буст, сценарии, кривые, coordinator с `FakeChannel` (существующие `CoordinatorChecks`, `ProfileAutomationTests`, `PresetLinkChecks` переезжают).
2. **AppModel** (`swift test`, без окон и без запуска приложения): фейки `FakeChannel`, `FakeClock`, `FakeNotifier`, `FakePrefs`; сценарии — буст и возврат, срабатывание триггера, восстановление профиля после сна, алерт о сбое вентилятора, отказ хелпера, выход → release.
3. **Инварианты безопасности** — отдельный набор: сбой записи / нет данных / сон / выход → вентиляторы у macOS.
4. **E2E**: `SmokeCheck` остаётся как есть.
5. `CoolingEngineChecks` хелпера остаются в Xcode test target.

### Порядок миграции (каждый шаг — зелёная сборка и тесты, отдельный коммит)

0. Стартовая точка — закоммиченное состояние: текущая незавершённая работа по локализации (26 изменённых файлов, `Localizable.xcstrings`) доводится и коммитится до шага 1.
1. Создать пакет, перенести чистые файлы ядра и `CoolingXPC.swift`, каталог строк ядра и `L()`/`AppLanguage`, расставить `public`, подключить к app, helper и тестам; тесты ядра — в пакет.
2. Убрать AppKit/CoreAudio/IOKit/ServiceManagement из ядра (`AppTheme`, части `Scenarios`/`AppPreferences` → приложение или порты).
3. `HelperRegistration` вместо `SMAppService.Status` в `CoolingCoordinator`; enum-состояние координатора.
4. `AppModel` → пакетный таргет `CoolingApp`, порты и `ingest`, замыкания `on…` → методы.
5. Переносить логику из `Monitor` в `AppModel` по одной фиче: профили+буст → триггеры+сценарии → алерты+уведомления → тюнинг → sleep/wake. После каждой — тесты слоя 2.
6. `StatusMenu` наблюдает модель.
7. Остаток `Monitor` → `AppDelegate`; раскладка папок `Features/`, `Adapters/`, `DesignSystem/`.

## Оставлено исполнителю

- Точные имена и сигнатуры портов и методов `AppModel`.
- Какие ещё чистые типы выделить в ядро при выносе из `Monitor`.
- Гранулярность файлов внутри `Features/` и `Adapters/`.
- Как именно подключить пакет к `xcodeproj` (local package reference).
- Дробление определения активности (CoreAudio, IOKit.ps, NSWorkspace) на порты; вынос C-вызова из `FanReadings.read()` в адаптер; склейка `reconcile()` между поллерами с разными интервалами; адаптация `SmokeCheck` к `AppDelegate`.
