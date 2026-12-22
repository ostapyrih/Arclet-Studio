Repeated runs start faster, and Studio works with git. Core 0.2.12 is inside.

**Update in the program:** the manager's Settings → Update both. From 0.1.6 or older, install this version once with the installer.

**Git**
- A new **Git** page: changes by lines of code and by objects and fields of a scene, commits, history of the game or one file, branches, Pull and Push.
- **From git** in the manager clones a game. A new game can start with its history.
- Scenes changed by two people are joined by objects. You choose only where both changed the same field.
- Studio uses the `git` program of your computer, which signs in itself. Studio does not see your password.
- Agents can look at changes and history through MCP. A commit, a push or discarding changes waits for your answer.

**Faster runs in the simulator**
- Studio compiles again only what changed. On our Linux machine a repeated run builds in 0.3 s instead of 4 to 5 s.
- The manager's SDK page shows the size of the build cache and clears it.

**Changed**
- The manager closes once a project is open. The editor's **Manager** button opens it again.
- The **Scene** page is always there. In a game drawn by its own code it says why there are no scenes.

New installation: `ArcletStudio-Setup-0.1.9.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.9_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Повторний запуск став швидшим, а Studio працює з git. Усередині Core 0.2.12.

**Оновлення в програмі:** «Налаштування» менеджера → «Оновити обидва». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Git**
- Нова сторінка **Git**: зміни по рядках коду та по обʼєктах і полях сцени, коміти, історія гри чи одного файлу, гілки, «Отримати» й «Надіслати».
- **З git** у менеджері клонує гру. Нова гра може одразу мати історію.
- Сцени, які змінили двоє, зливаються по обʼєктах. Вибирати треба лише там, де обидва змінили те саме поле.
- Studio працює з програмою `git` на твоєму компʼютері, і входить вона сама. Твого пароля Studio не бачить.
- Агенти через MCP бачать зміни та історію. Коміт, Push і скасування змін чекають на твою відповідь.

**Швидший запуск у симуляторі**
- Studio перезбирає лише те, що змінилось. На нашій машині з Linux повторна збірка триває 0,3 с замість 4–5 с.
- Сторінка «SDK» у менеджері показує розмір кеша збірки й очищає його.

**Змінено**
- Менеджер закривається, коли проєкт відкрився. Його повертає кнопка **Менеджер** у редакторі.
- Сторінка **Сцена** є завжди. У грі, яку малює власний код, вона пояснює, чому сцен немає.

Нове встановлення: `ArcletStudio-Setup-0.1.9.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.9_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
