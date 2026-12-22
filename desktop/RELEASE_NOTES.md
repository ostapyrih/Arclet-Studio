Studio now opens as two kinds of window, like a hub and an editor. Core 0.2.5 is inside.

- **Manager:** projects, SDK versions, build tools, updates and settings. It opens when you start Studio.
- **Editor:** a separate window for each project, with the game, its services and the project page. Open several games side by side; if one fails, the others keep running. Opening the same project again shows the window it already has.
- **Server builds:** the Project page signs in to Arclet ID with a code and shows how the server builds this version for each console, with the compiler's errors. This works on Windows too.
- **Updates** install only from the manager. If projects are open, it names them and waits until you close them.

Updating from 0.1.1: open **Settings**, choose **Update both**. New installation: `ArcletStudio-Setup-0.1.2.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.2_amd64.deb` for Ubuntu 22.04+ and Debian 12+. On Linux, signing in needs `secret-tool` (package `libsecret-tools`); the .deb installs it.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The game simulator has no sound yet. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Studio тепер відкривається вікнами двох видів, як хаб і редактор. Усередині Core 0.2.5.

- **Менеджер:** проєкти, версії SDK, інструменти збірки, оновлення й налаштування. Відкривається, коли запускаєш Studio.
- **Редактор:** окреме вікно для кожного проєкту з грою, її сервісами та сторінкою проєкту. Можна тримати кілька ігор поруч; якщо одна впаде, інші працюють далі. Якщо відкрити той самий проєкт ще раз, зʼявиться його наявне вікно.
- **Збірки на сервері:** на сторінці «Проєкт» можна увійти в Arclet ID за кодом і бачити, як сервер збирає цю версію для кожної консолі, разом із помилками компілятора. На Windows теж працює.
- **Оновлення** ставить лише менеджер. Якщо якісь проєкти відкриті, він назве їх і зачекає, поки ти їх закриєш.

Оновлення з 0.1.1: відкрий «Налаштування» й натисни «Оновити обидва». Нове встановлення: `ArcletStudio-Setup-0.1.2.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.2_amd64.deb` для Ubuntu 22.04+ і Debian 12+. На Linux для входу потрібен `secret-tool` (пакет `libsecret-tools`), .deb ставить його сам.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Звуку в симуляторі ще немає. Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
