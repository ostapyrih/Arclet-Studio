Compact devices, one place for files and assets, and components that say what they are for. Comes with Core 0.2.17.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**Fixed**
- "Install a compatible SDK first" for an SDK that was just installed: a new game sees it at once, and downloads the SDK by itself when there is none.

**Manager**
- Projects, account, SDK, updates and look are in one window again. Devices stay a window of their own.

**Devices**
- A narrow window with a list: name, screen, state, start or stop, and the rest under ⋮. A running console is shown above it with its power, HOME and sound buttons.

**Project panel**
- Folders on the left, the files of the open one on the right as pictures or a list. Drag a file onto the scene, into a field of the Inspector or to another folder, listen to sounds on their tiles, and find every action under ⋮ or the right button.
- A new prefab is a file at once. Deleting a prefab leaves its objects in the scenes as ordinary ones, and "Unpack" does that for one object.
- A picture or sound is deleted together with its asset. When something still needs it, the dialog says which object and scene.

**Add component**
- Groups, icons, search and a short explanation for each component. What cannot be added yet says what is missing. Adding an object to the scene looks the same.

**Mac**
- `ArcletStudio-0.1.14-arm64.dmg` for Apple silicon, `-x64.dmg` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows and Linux and in the window on Linux with a virtual console. Not checked yet: the new windows by hand on Windows and Mac.

New installation: `ArcletStudio-Setup-0.1.14.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.14_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Компактні пристрої, одне місце для файлів і асетів, і компоненти, які пояснюють, для чого вони. Разом із Core 0.2.17.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Виправлено**
- «Спершу встанови сумісний SDK», хоча SDK щойно встановлено: нова гра бачить його одразу, а якщо SDK немає, завантажує сама.

**Менеджер**
- Проєкти, акаунт, SDK, оновлення й вигляд знову в одному вікні. «Пристрої» лишаються окремим.

**Пристрої**
- Вузьке вікно зі списком: назва, екран, стан, запуск або зупинка, решта під ⋮. Увімкнена консоль показується над списком із кнопками вимкнення, HOME і звуку.

**Панель «Проєкт»**
- Ліворуч папки, праворуч файли відкритої, картинками або списком. Перетягуй файл на сцену, в поле інспектора чи в іншу папку, слухай звуки на плитках, а всі дії шукай під ⋮ або на правій кнопці.
- Новий префаб одразу стає файлом. Якщо видалити префаб, його обʼєкти лишаються у сценах звичайними; «Розпакувати» робить це для одного обʼєкта.
- Картинка чи звук видаляється разом з асетом. Якщо він ще потрібен, діалог назве обʼєкт і сцену.

**Додати компонент**
- Групи, іконки, пошук і коротке пояснення до кожного компонента. Недоступний каже, чого бракує. Додавання обʼєкта в сцену виглядає так само.

**Mac**
- `ArcletStudio-0.1.14-arm64.dmg` для Apple Silicon, `-x64.dmg` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Однаково відкрити».

Перевірено автотестами на Windows і Linux та у вікні на Linux з віртуальною консоллю. Ще не перевірено: нові вікна вручну на Windows і Mac.

Нове встановлення: `ArcletStudio-Setup-0.1.14.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.14_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
