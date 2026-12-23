A sign-in to GitHub is kept, and Studio asks for the author of commits once. Comes with Core 0.2.21.

**Update in the program:** Settings → Updates. From 0.1.6 or older, install this version once with the installer.

**GitHub**
- A sign-in in the browser is now saved by git. Before, Studio used it for one request, so the next step failed with "not signed in".
- When the sign-in is gone, the button to sign in comes back.
- If the browser does not open, choose the sign-in with a code in the window of git.
- GitHub CLI is not needed.

**Commits**
- The name and email come from git. If git has none, Studio asks once and saves them in git's settings for all projects, not in the game.

**Mac**
- The `.dmg` files are added when GitHub builds them: `-arm64` for Apple silicon, `-x64` for Intel, macOS 13 or newer. There is no Apple certificate, so allow the first start once: System Settings → Privacy & Security → Open Anyway.

Checked with automatic tests on Windows and Linux. The sign-in was not checked by hand on Windows or Mac.

New installation: `ArcletStudio-Setup-0.1.18.exe` for Windows 10 and 11, `sudo apt install ./arclet-studio_0.1.18_amd64.deb` for Ubuntu 22.04+ and Debian 12+. Your projects, settings and virtual consoles stay.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Вхід у GitHub зберігається, а імʼя для комітів Studio питає один раз. Разом із Core 0.2.21.

**Оновлення в програмі:** «Налаштування» → «Оновлення». З 0.1.6 і старіших один раз постав цю версію інсталятором.

**GitHub**
- Вхід через браузер тепер зберігає git. Раніше Studio використовувала його на один запит, і наступний крок падав з «не увійшов».
- Якщо вхід зник, кнопка входу повертається.
- Якщо браузер не відкрився, вибери у вікні git вхід за кодом.
- GitHub CLI не потрібен.

**Коміти**
- Імʼя й пошта беруться з git. Якщо їх там немає, Studio питає один раз і записує в налаштування git для всіх проєктів, а не в гру.

**Mac**
- Файли `.dmg` додадуться, коли GitHub їх збере: `-arm64` для Apple Silicon, `-x64` для Intel, macOS 13 або новіша. Сертифіката Apple немає, тому перший запуск треба один раз дозволити: «Системні параметри» → «Приватність і безпека» → «Все одно відкрити».

Перевірено автотестами на Windows і Linux. Сам вхід на Windows і Mac вручну не перевірено.

Нове встановлення: `ArcletStudio-Setup-0.1.18.exe` для Windows 10 і 11, `sudo apt install ./arclet-studio_0.1.18_amd64.deb` для Ubuntu 22.04+ і Debian 12+. Проєкти, налаштування й віртуальні консолі лишаються.

Сертифіката Microsoft для Windows ще немає, тому SmartScreen може перепитати: «Докладніше» → «Усе одно виконати». Архіви `desktop-*` потрібні для оновлень, качати їх не треба.
