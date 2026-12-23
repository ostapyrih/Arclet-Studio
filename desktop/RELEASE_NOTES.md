One undo for everything, a run of the scene you edit, and live values by a click in the game. Comes with Core 0.2.18.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**Editor**
- Ctrl+Z undoes scenes and files in one history, and brings back a deleted file.
- Next to Run, choose the whole game or the open scene.
- Click an object in the running game, in 2D or 3D, to see its live values.
- Errors are short messages over the panels, in your language for the known ones. The Console no longer jumps forward.
- The Inspector shows one thing, a file or an object. The buttons of a prefab are at the top.
- The hierarchy has icons, search and a menu under the right button.
- Files: choose several with Ctrl or Shift, duplicate with Ctrl+D, see scenes as pictures.
- One View menu for the panels, an errors-only filter in the Console, `main.cpp` first in a game with its own code, templates in the empty manager.

**Fixed**
- A Store field that could not be saved stops the upload or review instead of sending the old text. What you typed stays.
- After a Core failure a game chosen for Development no longer runs in Local by itself.
- Saving code never replaces a file that an agent, Git or another editor changed or deleted meanwhile. Studio keeps both and asks.
- An operation that hangs can be stopped, and Core restarted. A long build is not cut by time.

**Mac**
- `ArcletStudio-0.1.15-arm64.dmg` for Apple silicon, `-x64.dmg` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows and Linux; the editor also by hand in the window on Linux. Not checked by hand: Windows and Mac.

New installation: `ArcletStudio-Setup-0.1.15.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.15_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Одне скасування на все, запуск сцени, яку редагуєш, і живі значення одним кліком у грі. Разом із Core 0.2.18.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Редактор**
- Ctrl+Z скасовує зміни у сценах і файлах однією історією й повертає видалений файл.
- Біля «Запустити» вибери всю гру або відкриту сцену.
- Клацни обʼєкт у запущеній грі, у 2D чи 3D, щоб побачити його живі значення.
- Помилки показуються коротко поверх панелей, відомі перекладені. «Консоль» більше не вискакує сама.
- Інспектор показує щось одне: файл або обʼєкт. Кнопки префаба вгорі.
- Ієрархія має іконки, пошук і меню на правій кнопці.
- Файли: вибирай кілька із Ctrl або Shift, дублюй через Ctrl+D, сцени видно картинками.
- Одне меню «Вигляд» для панелей, фільтр помилок у «Консолі», гра з коду відкривається на `main.cpp`, шаблони в порожньому менеджері.

**Виправлено**
- Поле Store, яке не збереглося, зупиняє завантаження чи ревʼю, і старий текст не відправляється. Введене лишається.
- Після збою Core гра, вибрана для Development, більше не запускається сама в Local.
- Збереження коду не перезаписує файл, який тим часом змінив чи видалив агент, Git або інший редактор. Studio лишає обидві версії й питає.
- Операцію, що зависла, можна зупинити, а Core перезапустити. Довга збірка за часом не обривається.

**Mac**
- `ArcletStudio-0.1.15-arm64.dmg` для Apple Silicon, `-x64.dmg` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Однаково відкрити».

Перевірено автотестами на Windows і Linux, редактор ще й вручну у вікні на Linux. Вручну не перевірено: Windows і Mac.

Нове встановлення: `ArcletStudio-Setup-0.1.15.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.15_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
