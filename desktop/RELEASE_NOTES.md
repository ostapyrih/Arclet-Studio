Make a whole 2D game in Studio, try it on a virtual console and take it to the Store. Core 0.2.9 is inside.

**Make the game**
- **Levels:** paint tile layers with solid tiles, add areas, doors to other scenes, entry points and a camera.
- **Prefabs:** make one from an object and place copies. Change a value in one copy, then reset it or apply it to the prefab.
- **Animation, sound and menus:** clips from sprite frames, sounds on events, text in both languages, buttons and counters.
- **Code tab:** highlighting, SDK hints and a jump from a build error to its line.
- **Play Mode:** pause, go one frame at a time and change values while the game runs. Press **Keep** to take a value to the scene.
- **New platformer template:** a menu, two levels, coins and a door.

**Run it**
- **Devices:** create a virtual Breadboard Mono, Kodeck or H1 with the real Arclet OS, or choose a console on USB next to **Run**.
- **Sound** of the simulator and of a virtual Kodeck plays in Studio.
- **Tools:** Studio offers to install the emulator, the console compiler and the tools for server code when a run needs them. It shows their size, updates and removes them.
- **Services:** what each service holds in Local, and a switch to Development, which starts the server's build on Breadboard Mono by USB.
- **Game profiler** in Telemetry: frame rate, time per frame, memory and stack over the last minute. Some values of a console need the next Arclet OS and show “—” until then.
- **Server profiler** in Services: every call of the server code on a timeline, the slowest ones, and a comparison of two runs.

**Publish it**
- **Account:** sign in to Arclet ID once with a code in the browser.
- **Store page** in the editor: texts, category, icon, cover and screenshots, also from the running game.
- **Server:** create the project or link the game to one you already have, upload a version, see its build for each console and send it to review. A reviewer still approves and publishes on the website.
- **Compare with the server** before sending: Studio shows what goes there, what comes from the website, and asks field by field when both sides changed.

Local Database and Files follow the new server: rules guard players only, so `isServer` is gone, and space is limited by volume, not by the number of objects.

Agents (MCP) can do all of this too. Deleting, sending to the server, USB and Development wait for your confirmation.

Scenes need SDK 0.2.4. Studio offers to move a game with scenes from an older SDK. Games made only of your own code keep their SDK. Building a game with server code for a console still needs `clang` and `wasm-ld` of your system; the simulator does not.

Updating from 0.1.5: close the open projects, then in the manager open **Settings** and choose **Update both**. New installation: `ArcletStudio-Setup-0.1.6.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.6_amd64.deb` for Ubuntu 22.04+ and Debian 12+.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Зроби в Studio цілу 2D-гру, перевір її на віртуальній консолі й доведи до Store. Усередині Core 0.2.9.

**Зробити гру**
- **Рівні:** малюй шари тайлів із твердими тайлами, додавай області, двері до інших сцен, точки входу й камеру.
- **Префаби:** зроби префаб з обʼєкта й розстав копії. Значення можна змінити в одній копії, а потім скинути або застосувати до префаба.
- **Анімація, звук і меню:** кліпи з кадрів спрайта, звуки на події, текст двома мовами, кнопки й лічильники.
- **Вкладка коду:** підсвічування, підказки SDK і перехід від помилки збірки до рядка.
- **Play Mode:** став на паузу, йди по кадру й міняй значення під час гри. «Залишити» переносить значення у сцену.
- **Новий шаблон платформера:** меню, два рівні, монети й двері.

**Запустити**
- **Пристрої:** створи віртуальну Breadboard Mono, Kodeck або H1 зі справжньою Arclet OS чи вибери консоль на USB біля «Запустити».
- **Звук** симулятора й віртуальної Kodeck грає в Studio.
- **Інструменти:** Studio сама пропонує встановити емулятор, компілятор для консолей та інструменти серверного коду, коли вони потрібні для запуску. Показує розмір, оновлює й видаляє їх.
- **Сервіси:** що зберігає кожен сервіс у Local, і перемикач на Development, який запускає збірку із сервера на Breadboard Mono по USB.
- **Профайлер гри** в «Телеметрії»: FPS, час кадру, памʼять і стек за останню хвилину. Деякі значення консолі зʼявляться з наступною Arclet OS, доти там «—».
- **Профайлер сервера** в «Сервісах»: кожен виклик серверного коду на шкалі часу, найповільніші виклики й порівняння двох запусків.

**Опублікувати**
- **Акаунт:** увійди в Arclet ID один раз за кодом у браузері.
- **Сторінка Store** в редакторі: тексти, категорія, іконка, обкладинка і знімки, також із запущеної гри.
- **Сервер:** створи проєкт або привʼяжи гру до наявного, завантаж версію, дивись збірку для кожної консолі й надішли на ревʼю. Схвалює й публікує гру рецензент на сайті.
- **Порівняння із сервером** перед надсиланням: Studio показує, що піде туди і що прийде із сайту, а де змінено з обох боків, питає про кожне поле.

База й файли в Local працюють за правилами нового сервера: вони обмежують лише гравців, тож `isServer` більше немає, а місце рахується за обсягом, а не за кількістю обʼєктів.

Агенти (MCP) теж усе це вміють. Видалення, надсилання на сервер, USB і Development чекають твого підтвердження.

Сценам потрібен SDK 0.2.4. Гру зі сценами на старішому SDK Studio запропонує перевести. Ігри лише з власним кодом лишаються на своєму SDK. Щоб зібрати під консоль гру із серверним кодом, поки потрібні `clang` і `wasm-ld` у системі; для симулятора вони не потрібні.

Оновлення з 0.1.5: закрий відкриті проєкти, потім у менеджері відкрий «Налаштування» й натисни «Оновити обидва». Нове встановлення: `ArcletStudio-Setup-0.1.6.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.6_amd64.deb` для Ubuntu 22.04+ і Debian 12+.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
