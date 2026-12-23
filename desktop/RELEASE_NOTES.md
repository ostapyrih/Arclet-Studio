Studio is now one editor window, 3D scenes work without code, and there is a version for Mac. Core 0.2.16 is inside.

**Update in the program:** Settings → Update both. From 0.1.6 or older, install this version once with the installer.

**One editor instead of nine pages**
- Hierarchy or git on the left, the scene, the game and open files in tabs, the inspector on the right, the project, console, services and profiler below. The game can stand beside the scene. Studio remembers the panels and tabs.
- Devices have their own window. The game, its Store page, the account, SDK and updates are in the Settings and Store window.

**3D scenes**
- New game → 3D island. Import OBJ models with textures, move, turn and scale objects with the mouse, set the camera, light and materials. You see the triangles and memory.
- For colour screens only. Your game needs SDK 0.2.9; Studio offers it when you open a game.
- Virtual colour consoles get the 3D driver by themselves. A real console needs "Software 3D" from the Store.

**Also new**
- Build the `.arc` locally in Settings → Versions and review.
- Agents can do all of this through MCP.
- The menu of a virtual console no longer stops for seconds while it checks for updates. Needs Arclet OS 0.2.27: reset the console once in Devices, which erases its games and saves.

**Mac**
- `ArcletStudio-0.1.13-arm64.dmg` for Apple silicon, `-x64.dmg` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows, Linux and macOS, in the window on Linux, and on virtual consoles. Not checked yet: 3D on a real colour console, the first start and an update on a person's Mac.

New installation: `ArcletStudio-Setup-0.1.13.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.13_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Studio тепер одне вікно редактора, 3D-сцени працюють без коду, і є версія для Mac. Усередині Core 0.2.16.

**Оновлення в програмі:** «Налаштування» → «Оновити обидва». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Один редактор замість девʼяти сторінок**
- Ліворуч ієрархія або git, у центрі вкладками сцена, гра й відкриті файли, праворуч інспектор, унизу проєкт, консоль, сервіси та профайлер. Гру можна поставити поруч зі сценою. Studio памʼятає панелі й вкладки.
- Пристрої мають власне вікно. Гра, її сторінка в Store, акаунт, SDK та оновлення живуть у вікні «Налаштування і Store».

**3D-сцени**
- «Нова гра» → «3D-острів». Імпортуй моделі OBJ з текстурами, рухай, повертай і масштабуй обʼєкти мишкою, налаштовуй камеру, світло й матеріали. Видно трикутники й памʼять.
- Лише для кольорових екранів. Грі потрібен SDK 0.2.9; Studio запропонує його, коли відкриєш гру.
- Віртуальні кольорові консолі отримують драйвер 3D самі. Справжній консолі потрібен «Software 3D» зі Store.

**Ще нове**
- Локальна збірка `.arc`: «Налаштування» → «Версії та ревʼю».
- Агенти вміють усе це через MCP.
- Меню віртуальної консолі більше не завмирає на кілька секунд, поки вона перевіряє оновлення. Потрібна Arclet OS 0.2.27: один раз скинь консоль на «Пристроях», це зітре її ігри й збереження.

**Mac**
- `ArcletStudio-0.1.13-arm64.dmg` для Apple Silicon, `-x64.dmg` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Однаково відкрити».

Перевірено автотестами на Windows, Linux і macOS, у вікні на Linux та на віртуальних консолях. Ще не перевірено: 3D на справжній кольоровій консолі, перший запуск і оновлення на Mac людини.

Нове встановлення: `ArcletStudio-Setup-0.1.13.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.13_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
