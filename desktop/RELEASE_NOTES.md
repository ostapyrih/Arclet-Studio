Sound and graphics of a 2D game without code, and a Files page you can work in. Core 0.2.14 is inside.

**Update in the program:** the manager's Settings → Update both. From 0.1.6 or older, install this version once with the installer.

**Two steps after the update**
- **Your games move to SDK 0.2.7:** Studio offers it when you open a game. Games built with it need Arclet OS 0.2.25 or newer on the console.
- **Reset your virtual consoles once:** the Devices page → Reset. They keep their old system until then. A reset erases the games and saves on that virtual console.

**Sound in scenes**
- Volume, left and right, repeat and stop for every sound, in the inspector.
- Music goes on when the next scene asks for the same song.
- Listen to a sound or a song in the inspector or with a click in the asset list.
- Stereo in the simulator. A console with one speaker plays both sides together.

**Graphics in scenes**
- **Background and layers:** a scene colour, drawing order, distant layers that move slower than the camera, and a picture repeated across the screen.
- **Shapes** without a picture: rectangle, circle and line. Mono has its own colour for them and for the background.
- **Particles** at the start, on touch, when an object disappears or on a button, all the time, or from a script.
- **Sprites** have a frame and a flip; scenes change behind a curtain or blinds.
- The Platformer template shows all of this.

**Two kinds of games**
- A game is made either of scenes or of its own C++ code. The name of the game shows which, and the New Game window has the templates in two groups.
- A game that mixes both no longer builds, and Studio says what to remove. If you keep the code, delete `studio.json` and the `scenes` folder.

**Files**
- Rename (F2), delete, move with the mouse, create `.h` files, show in the folder. Scenes and assets follow the new name; `#include` lines you change yourself.
- A file the game uses is not deleted. What you deleted can be restored.
- Search in the text of files. The list refreshes when an agent or another program changes files.
- Delete no longer removes a letter in the open file after you jump to a line from the Console.

**Consoles**
- A reset of the board ends the session in Studio; a crash is shown as an error.
- HOME closes the game on both virtual consoles.

Checked on virtual consoles and in the simulator. We have not listened to the new sound on a real console or on two speakers yet.

New installation: `ArcletStudio-Setup-0.1.11.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.11_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Звук і графіка 2D-гри без коду та зручна сторінка «Файли». Усередині Core 0.2.14.

**Оновлення в програмі:** «Налаштування» менеджера → «Оновити обидва». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**Два кроки після оновлення**
- **Ігри переходять на SDK 0.2.7:** Studio запропонує це, коли відкриєш гру. Зібраним з ним іграм потрібна Arclet OS 0.2.25 або новіша на консолі.
- **Один раз скинь свої віртуальні консолі:** сторінка «Пристрої» → «Скинути». До того на них лишається стара система. Скидання стирає ігри та збереження на цій віртуальній консолі.

**Звук у сценах**
- Гучність, ліво й право, повтор і зупинка для кожного звуку в інспекторі.
- Музика грає далі, коли наступна сцена просить ту саму мелодію.
- Звук чи мелодію можна послухати в інспекторі або кліком у списку асетів.
- Стерео в симуляторі. Консоль з одним динаміком грає обидва боки разом.

**Графіка в сценах**
- **Фон і шари:** колір сцени, порядок малювання, далекі шари, що рухаються повільніше за камеру, і картинка, повторена на весь екран.
- **Фігури** без картинки: прямокутник, коло й лінія. Для Mono в них і у фону окремий колір.
- **Частинки** на старт, дотик, зникнення обʼєкта чи кнопку, постійні або зі скрипта.
- **Спрайти** мають кадр і віддзеркалення; сцени змінюються через завісу або жалюзі.
- Усе це показує шаблон «Платформер».

**Два види ігор**
- Гра складається або зі сцен, або з власного коду на C++. Вид видно біля назви гри, а у вікні «Нова гра» шаблони розділені на дві групи.
- Гра, яка змішує обидва, більше не збирається, і Studio каже, що прибрати. Якщо лишаєш код, видали `studio.json` і папку `scenes`.

**Файли**
- Перейменування (F2), видалення, перетягування мишкою, створення `.h`, показ у папці. Сцени й асети самі підхоплюють нову назву; рядки `#include` міняєш вручну.
- Файл, який гра використовує, не видаляється. Видалене можна повернути.
- Пошук у тексті файлів. Список оновлюється сам, коли файли змінив агент чи інша програма.
- Delete більше не стирає літеру у відкритому файлі після переходу на рядок із Консолі.

**Консолі**
- Скидання плати завершує сесію у Studio; збій показується як помилка.
- HOME закриває гру на обох віртуальних консолях.

Перевірено на віртуальних консолях і в симуляторі. Нового звуку на справжній консолі та на двох динаміках ми ще не слухали.

Нове встановлення: `ArcletStudio-Setup-0.1.11.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.11_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
