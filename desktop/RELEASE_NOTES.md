2D scenes with movement, enemies, lives and records without code. Online games run on your computer with Player 1 and Player 2, and a game goes to GitHub with one button. Core 0.2.15 is inside.

**Update in the program:** the manager's Settings → Update both. From 0.1.6 or older, install this version once with the installer.

**Three steps after the update**
- **Your games move to SDK 0.2.8:** Studio offers it when you open a game. Games that use the new stereo sound need Arclet OS 0.2.25 or newer.
- **Update your console to Arclet OS 0.2.26** to use Local services on it over USB.
- **Reset your virtual consoles once:** the Devices page → Reset. They keep their old system until then. A reset erases the games and saves on that virtual console.

**Online without accounts**
- **Local:** matches, Cloud Database, Files and server code work on virtual consoles and on a real console connected by USB, without the internet or an account. The console plays as Player 1, the second one as Player 2. The second can be a virtual console or a board on USB. Achievements work in the simulator only.
- **Development:** virtual consoles sign in as test players by themselves; your own sign-in in Studio is enough. The Devices page shows who plays and can choose your profile instead.

**GitHub**
- Put a game on GitHub: Studio creates the repository, private unless you change it, and sends the game.
- Choose one of your repositories to download in the manager, or link a game to one you have. If it has other files, Studio asks before joining them.
- Git signs in, in the browser. Studio does not keep the password or the token.

**2D scenes**
- **Movement:** speed, gravity, bounce, turning at walls and ledges, one-way floors, and moving platforms that carry objects. The way of a platform is drawn in the scene.
- **Numbers of the game:** coins, lives and a record for all scenes, kept after the game ends if you want. Objects can appear only while a number fits. You see and change the numbers while the game runs.
- **Appearing and disappearing:** bullets, enemies and coins from prefabs; objects go after a time, outside the screen, at a wall or on a touch.
- **Tiles and camera:** animated tiles, tiles a script changes, a smooth camera and shaking.
- **Editor:** choose several objects with Ctrl or Shift, copy and paste them between scenes.
- The Platformer template now has enemies, a lift, lives and a record.

Checked with automatic tests and on virtual consoles. Not checked yet: Local services on a real console, and GitHub with a real account (we used a test server).

New installation: `ArcletStudio-Setup-0.1.12.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.12_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

2D-сцени з рухом, ворогами, життями й рекордом без коду. Онлайн-ігри працюють на твоєму компʼютері з Player 1 і Player 2, а гра потрапляє на GitHub однією кнопкою. Усередині Core 0.2.15.

**Оновлення в програмі:** «Налаштування» менеджера → «Оновити обидва». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Три кроки після оновлення**
- **Ігри переходять на SDK 0.2.8:** Studio запропонує це, коли відкриєш гру. Іграм із новим стереозвуком потрібна Arclet OS 0.2.25 або новіша.
- **Онови консоль до Arclet OS 0.2.26**, щоб сервіси Local працювали на ній по USB.
- **Один раз скинь свої віртуальні консолі:** сторінка «Пристрої» → «Скинути». До того на них лишається стара система. Скидання стирає ігри та збереження на цій віртуальній консолі.

**Онлайн без акаунтів**
- **Local:** матчі, Cloud Database, Files і серверний код працюють на віртуальних консолях і на справжній консолі по USB, без інтернету й акаунта. Консоль грає як Player 1, друга як Player 2. Другою може бути віртуальна консоль або плата на USB. Досягнення працюють лише в симуляторі.
- **Development:** віртуальні консолі самі входять тестовими гравцями, вистачає твого входу в Studio. На «Пристроях» видно, хто грає, і там можна вибрати власний профіль.

**GitHub**
- Виклади гру на GitHub: Studio створить репозиторій, приватний, якщо не змінити, і надішле туди гру.
- Вибери свій репозиторій у менеджері та скачай його або звʼяжи гру з наявним. Якщо там інші файли, Studio спитає, перш ніж їх обʼєднувати.
- Входить сам git, у браузері. Studio не зберігає ні пароля, ні токена.

**2D-сцени**
- **Рух:** швидкість, гравітація, відскок, розворот біля стін і країв, платформи, на які застрибують знизу, і рухомі платформи, що возять обʼєкти. Маршрут платформи видно в сцені.
- **Числа гри:** монети, життя й рекорд для всіх сцен, за бажання вони зберігаються після виходу. Обʼєкт може зʼявлятись, лише поки число підходить. Числа видно й можна міняти, поки гра йде.
- **Поява і зникнення:** кулі, вороги й монети з префабів; обʼєкти зникають за часом, поза екраном, біля стіни або від дотику.
- **Тайли й камера:** анімовані тайли, тайли, які міняє скрипт, плавна камера і трясіння.
- **Редактор:** вибір кількох обʼєктів через Ctrl або Shift, копіювання між сценами.
- Шаблон «Платформер» тепер має ворогів, ліфт, життя й рекорд.

Перевірено автотестами й на віртуальних консолях. Ще не перевірено: сервіси Local на справжній консолі та GitHub зі справжнім акаунтом (ми брали тестовий сервер).

Нове встановлення: `ArcletStudio-Setup-0.1.12.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.12_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
