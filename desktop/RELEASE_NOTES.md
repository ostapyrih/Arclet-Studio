Games with scenes of an older SDK open again, and Studio keeps the settings files of a game itself. Comes with Core 0.2.20.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**Changing the SDK of a game**
- A component that the new SDK no longer has does not stop the change. The scene opens, the old component is marked in red with what to use instead, and you can remove it. The build waits until all of them are gone. There is no converter.

**Settings of the game**
- Settings → Game now has the screens, features, buttons, memory, online rooms, server code and achievements.
- Project no longer shows `game.json`, `studio.json` and `assets.json`. Scenes and prefabs open in the editor, not as text.

**AI agents**
- A new tool, `game_settings`. Studio's tools refuse to read or write the files that Studio keeps and name the right tool instead.
- `AGENTS.md` has new rules. In an older game it is renewed when you open the game, unless you changed it. **Add AGENTS.md to the game** also adds a rule that keeps Claude Code from editing these files directly.

**Mac**
- The `.dmg` files are added when GitHub builds them: `-arm64` for Apple silicon, `-x64` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows and Linux, and by hand in the window on Linux with an older platformer. Not checked by hand: Windows and Mac.

New installation: `ArcletStudio-Setup-0.1.17.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.17_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Ігри зі сценами старішого SDK знову відкриваються, а файли налаштувань гри веде сама Studio. Разом із Core 0.2.20.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Перехід гри на інший SDK**
- Компонент, якого в новому SDK вже немає, не зупиняє перехід. Сцена відкривається, старий компонент позначений червоним з підказкою, чим його замінити, і його можна видалити. Збірка чекає, поки їх не лишиться. Конвертера немає.

**Налаштування гри**
- У «Налаштування» → «Гра» тепер є екрани, можливості, кнопки, памʼять, онлайн-кімнати, код сервера й досягнення.
- «Проєкт» більше не показує `game.json`, `studio.json` і `assets.json`. Сцени й префаби відкриваються в редакторі, а не текстом.

**AI-агенти**
- Новий інструмент `game_settings`. Файли, які веде Studio, її інструменти не читають і не записують, а називають потрібний інструмент.
- В `AGENTS.md` нові правила. У старішій грі він оновиться, коли її відкриєш, якщо ти його не міняв. Кнопка «Додати AGENTS.md у гру» додає ще й правило, яке не дає Claude Code правити ці файли напряму.

**Mac**
- Файли `.dmg` додадуться, коли GitHub їх збере: `-arm64` для Apple Silicon, `-x64` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Все одно відкрити».

Перевірено автотестами на Windows і Linux та вручну у вікні на Linux зі старішим платформером. Вручну не перевірено: Windows і Mac.

Нове встановлення: `ArcletStudio-Setup-0.1.17.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.17_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Сертифіката Microsoft для Windows ще немає, тому SmartScreen може перепитати: «Докладніше» → «Усе одно виконати». Архіви `desktop-*` потрібні для оновлень, качати їх не треба.
