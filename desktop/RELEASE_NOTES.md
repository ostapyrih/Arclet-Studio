Building blocks instead of ready answers: events, several scripts on an object, 2D and 3D in one scene. Comes with Core 0.2.19 and needs game SDK 0.2.10.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**Games made of scenes change.** Spawner, Life, Count, Condition and Sound became one Event; Exit, Entry and Transition became a script. There is no converter: change an older game by hand, the new Platformer template shows how.

**Components**
- Event: choose when (start, touch, button, time, number, wall) and what to do, one action after another.
- Several scripts on one object. Any component can be switched off, and a script changes components during the game.
- A touch has a beginning, a stay and an end.
- A script opens another scene and says at which object the hero appears.

**2D and 3D together**
- A scene may have several cameras; the active one decides whether the flat world or the models are seen. A script or an event switches them during the game. In the 3D template, B opens a flat map.
- A red number above the scene shows what would stop the build, such as 3D objects without a 3D camera.

**Mono**
- Pictures become clear black and white instead of a pattern of dots. The Inspector shows the result; you can set the brightness, bring the dots back or give your own picture.

**Mac**
- The `.dmg` files are added when GitHub builds them: `-arm64` for Apple silicon, `-x64` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows and Linux, by hand in the window on Linux, and with the 3D template on virtual consoles. Not checked by hand: Windows, Mac and a real console.

New installation: `ArcletStudio-Setup-0.1.16.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.16_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Цеглинки замість готових рішень: події, кілька скриптів на обʼєкті, 2D і 3D в одній сцені. Разом із Core 0.2.19, потрібен ігровий SDK 0.2.10.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Ігри зі сцен змінюються.** «Поява», «Зникнення», «Лічильник», «Умова» і «Звук» стали однією «Подією», а «Вхід», «Вихід» і «Перехід» скриптом. Конвертера немає: старішу гру треба поправити вручну, як це робиться, видно в новому шаблоні «Платформер».

**Компоненти**
- «Подія»: вибери, коли (старт, дотик, кнопка, час, число, стіна) і що зробити, дія за дією.
- Кілька скриптів на одному обʼєкті. Будь-який компонент можна вимкнути, а скрипт змінює компоненти під час гри.
- Дотик має початок, тривання й кінець.
- Скрипт відкриває іншу сцену й каже, біля якого обʼєкта зʼявиться герой.

**2D і 3D разом**
- У сцені може бути кілька камер; активна вирішує, видно плоский світ чи моделі. Перемикає їх скрипт або подія під час гри. У шаблоні 3D кнопка B відкриває пласку мапу.
- Червоне число над сценою показує, що зупинить збірку, наприклад 3D-обʼєкти без 3D-камери.

**Mono**
- Картинки стають чіткими чорно-білими замість сітки крапок. Результат видно в інспекторі; можна задати яскравість, повернути крапки або взяти власну картинку.

**Mac**
- Файли `.dmg` додаються, коли GitHub їх збере: `-arm64` для Apple Silicon, `-x64` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Однаково відкрити».

Перевірено автотестами на Windows і Linux, вручну у вікні на Linux, а шаблон 3D ще й на віртуальних консолях. Вручну не перевірено: Windows, Mac і справжня консоль.

Нове встановлення: `ArcletStudio-Setup-0.1.16.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.16_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
