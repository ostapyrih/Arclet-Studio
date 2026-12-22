Two virtual consoles play together. Core 0.2.13 is inside.

**Update in the program:** the manager's Settings → Update both. From 0.1.6 or older, install this version once with the installer.

**Reset your virtual consoles once:** the Devices page → Reset. They keep their old system until then, and what is new below needs Arclet OS 0.2.24. A reset erases the games and saves on that virtual console.

**Virtual consoles**
- **Two side by side:** choose a second console next to the first and press Run. The game starts on both; click a screen to send it the buttons.
- **ESP-NOW:** virtual consoles running on this computer hear each other, as if in one room.
- **Online:** games with matches, Cloud Database, Files and server code are no longer refused. A match needs two different Arclet ID accounts, one on each console. We have not played a match through Arclet Network this way yet.
- **Development:** the server's build of your version runs on a virtual console too, not only on a Breadboard Mono over USB. Not tried with a real account yet.
- **Memory:** the virtual Mono gives a game about as much memory as a real one. Kodeck and H1 have no such limit yet, and the speed of a virtual console is not that of a real one.
- A short press no longer counts twice when the computer is busy.

**Fixed**
- **Scene errors:** the page says what is wrong in the file, and the text can be copied. A game whose scenes are broken no longer starts silently: the build stops, or the Console says that a game with its own code runs without them.
- **`assets.json`** in a wrong form gives a clear message instead of a Python `TypeError`.
- **Git on Windows** is found even if it was installed after Studio started, for example with winget.
- **USB** shows only consoles, by name, not COM1. Studio reads the name once: press Check on the Devices page; the console restarts.

**Agents**
- They now see scene errors and get the formats of the project files.
- New games come with `AGENTS.md` and `CLAUDE.md`. For your existing game: Project → Connect an agent → Add AGENTS.md to the game.
- They can start two consoles through MCP as well.

New installation: `ArcletStudio-Setup-0.1.10.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.10_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Дві віртуальні консолі грають разом. Усередині Core 0.2.13.

**Оновлення в програмі:** «Налаштування» менеджера → «Оновити обидва». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Один раз скинь свої віртуальні консолі:** сторінка «Пристрої» → «Скинути». До того на них лишається стара система, а новому нижче потрібна Arclet OS 0.2.24. Скидання стирає ігри та збереження на цій віртуальній консолі.

**Віртуальні консолі**
- **Дві поруч:** вибери другу консоль біля першої й натисни «Запустити». Гра стартує на обох; кнопки йдуть тій, на екран якої ти клацнув.
- **ESP-NOW:** віртуальні консолі, запущені на цьому компʼютері, чують одна одну, ніби в одній кімнаті.
- **Онлайн:** ігри з матчами, Cloud Database, Files і серверним кодом більше не відхиляються. Для матчу потрібні два різні акаунти Arclet ID, по одному на консоль. Матч через Arclet Network ми так ще не грали.
- **Development:** збірка твоєї версії із сервера запускається й на віртуальній консолі, а не лише на Breadboard Mono через USB. Зі справжнім акаунтом ще не перевірено.
- **Памʼять:** віртуальна Mono дає грі приблизно стільки памʼяті, скільки справжня. Для Kodeck і H1 такого обмеження ще немає, а швидкість віртуальної консолі не така, як у справжньої.
- Коротке натискання більше не рахується двічі, коли компʼютер зайнятий.

**Виправлено**
- **Помилки сцен:** сторінка каже, що не так у файлі, і текст можна скопіювати. Гра зі зламаними сценами більше не запускається мовчки: збірка зупиняється, а якщо гра має власний код, Console попереджає, що вона працює без сцен.
- **`assets.json`** у неправильному форматі дає зрозуміле повідомлення замість `TypeError` із Python.
- **Git на Windows** знаходиться, навіть якщо його встановили після запуску Studio, наприклад через winget.
- **USB** показує лише консолі, за іменами, без COM1. Імʼя Studio дізнається один раз: натисни «Перевірити» на сторінці «Пристрої», консоль при цьому перезапуститься.

**Агенти**
- Тепер бачать помилки сцен і мають опис форматів файлів проєкту.
- Нові ігри мають `AGENTS.md` і `CLAUDE.md`. Для наявної гри: «Проєкт» → «Підключити агента» → «Додати AGENTS.md у гру».
- Теж можуть запускати дві консолі через MCP.

Нове встановлення: `ArcletStudio-Setup-0.1.10.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.10_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
