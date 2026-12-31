The mouse is now a finger on the simulator's touch panel. Comes with Core 0.2.25, SDK 0.2.12 and CLI 0.2.16.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**Touch**
- Click or drag on the picture of the color simulator: the game sees a finger, as on Kodeck v0.5 with Arclet OS 0.2.31. The mono simulator and virtual consoles have no touch panel.
- An agent can touch the panel too: the `press` tool takes `touch` with a position.

**SDK 0.2.12**
- Lists, confirmations, toggles and sliders of `arc::game_ui` work by finger. The Star Courier example shows how. Games on SDK 0.2.11 still run and are still accepted.

**USB**
- A game starts on a console more reliably when its answers arrive in parts, and a failed start says why.

**Mac**
- The `.dmg` files are added when GitHub builds them: `-arm64` for Apple silicon, `-x64` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows, Linux and macOS.

New installation: `ArcletStudio-Setup-0.1.21.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.21_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Миша тепер працює як палець на сенсорному екрані симулятора. Разом із Core 0.2.25, SDK 0.2.12 і CLI 0.2.16.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Сенсорний екран**
- Клацай чи тягни мишею по картинці кольорового симулятора: гра бачить палець, як на Kodeck v0.5 з Arclet OS 0.2.31. У моно-симулятора й віртуальних консолей сенсорного екрана немає.
- Агент теж може торкатися екрана: інструмент `press` приймає `touch` із координатами.

**SDK 0.2.12**
- Списки, підтвердження, перемикачі й повзунки `arc::game_ui` працюють пальцем. Як саме, показує приклад Star Courier. Ігри на SDK 0.2.11 далі запускаються й приймаються.

**USB**
- Гра надійніше запускається на консолі, коли відповіді приходять частинами, а невдалий запуск пояснює причину.

**Mac**
- Файли `.dmg` додадуться, коли GitHub їх збере: `-arm64` для Apple Silicon, `-x64` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Все одно відкрити».

Перевірено автотестами на Windows, Linux і macOS.

Нове встановлення: `ArcletStudio-Setup-0.1.21.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.21_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Сертифіката Microsoft для Windows ще немає, тому SmartScreen може перепитати: «Докладніше» → «Усе одно виконати». Архіви `desktop-*` потрібні для оновлень, качати їх не треба.
