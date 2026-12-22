Virtual consoles work on Windows, and Studio moves to game SDK 0.2.6. Core 0.2.10 is inside.

**Install this version once with the installer.** Studio 0.1.6 cannot update to it by itself; later versions update in the program again.

**Fixed**
- **Games on a virtual console:** Windows lost some bytes of a game on its way, and the console answered “truncated image”.
- **Virtual Kodeck** starts on a slow computer: its sound no longer takes all the time of the console. If any console still does not start, Studio starts it once more by itself. A console you made before keeps its old Arclet OS: reset it once in **Devices** (this erases its games and saves).
- **Tools for server code** download on a Windows that does not have the needed root certificates yet. A broken download continues, and a failure says what went wrong.
- **Keys of a game** no longer move the buttons and lists of Studio around it.
- **Console text** can be selected and copied.
- **Store page:** a server build shows its step and how long it runs, instead of a still “building”.

**New**
- **Server code** in Local reads and writes Database and Files, as on Arclet Network. A server module can be up to 1 MiB and is never inside the game package.
- **PCM stream:** games can play their own sound mix. A console needs Arclet OS 0.2.22.

**SDK 0.2.6 is the oldest one Studio works with.** For an older game, open its **Project** page and choose **Move to SDK**.

Known: the home menu of a virtual console may stop for a few seconds while the console talks to the network after its start.

New installation: `ArcletStudio-Setup-0.1.7.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.7_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Віртуальні консолі працюють на Windows, а Studio переходить на ігровий SDK 0.2.6. Усередині Core 0.2.10.

**Цю версію один раз постав інсталятором.** Studio 0.1.6 не може оновитись до неї сама; наступні версії знову оновлюватимуться в програмі.

**Виправлено**
- **Ігри на віртуальній консолі:** Windows губила частину байтів гри дорогою, і консоль відповідала «truncated image».
- **Віртуальна Kodeck** запускається й на повільному компʼютері: звук більше не забирає в консолі весь час. Якщо якась консоль усе ж не стартувала, Studio сама запускає її ще раз. У раніше створеної консолі лишається стара Arclet OS: один раз скинь її на сторінці «Пристрої» (ігри й збереження на ній зітруться).
- **Інструменти серверного коду** завантажуються й на Windows, де ще немає потрібних кореневих сертифікатів. Обірване завантаження продовжується, а помилка пояснює причину.
- **Кнопки гри** більше не рухають кнопки й списки Studio навколо неї.
- **Текст у Console** можна виділити й скопіювати.
- **Сторінка Store:** збірка на сервері показує крок і скільки вона триває, а не просто «building».

**Нове**
- **Серверний код** у Local читає й записує базу та файли, як на Arclet Network. Серверний модуль може мати до 1 МіБ і ніколи не лежить у пакеті гри.
- **PCM-потік:** гра може відтворювати власний звук. Консолі потрібна Arclet OS 0.2.22.

**SDK 0.2.6 тепер найстаріший, з яким працює Studio.** Для старішої гри відкрий сторінку «Проєкт» і натисни «Перейти на SDK».

Відомо: меню віртуальної консолі після старту інколи завмирає на кілька секунд, поки консоль працює з мережею.

Нове встановлення: `ArcletStudio-Setup-0.1.7.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.7_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
