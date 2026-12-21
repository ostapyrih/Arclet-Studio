Arclet Studio Desktop now has a real installer. It replaces 0.1.0, which was only an archive. Core 0.2.4 is inside.

- **Windows 10 and 11:** run `ArcletStudio-Setup-0.1.1.exe`. No administrator rights, no separate compiler: games run right after installing the SDK in Studio.
- **Ubuntu 22.04+ and Debian 12+:** `sudo apt install ./arclet-studio_0.1.1_amd64.deb`.
- **Fixed on Windows:** the SDK could not be installed, and games did not build when a folder or the user name was not in Latin letters.
- When a game does not build, the console shows the compiler's errors with the file and line.
- Shortcuts, a proper uninstaller and the Arclet icon. Installing over an older version keeps projects and settings.
- Next versions install from **Settings** in Studio.

The Windows program has no Microsoft certificate yet, so SmartScreen may ask: More info → Run anyway. The game simulator has no sound yet. The `desktop-*` archives are for the updater, you do not need them.

## Українською

Arclet Studio Desktop тепер має справжній інсталятор. Він замінює 0.1.0, де був лише архів. Усередині Core 0.2.4.

- **Windows 10 і 11:** запусти `ArcletStudio-Setup-0.1.1.exe`. Права адміністратора й окремий компілятор не потрібні: ігри запускаються одразу після встановлення SDK у Studio.
- **Ubuntu 22.04+ і Debian 12+:** `sudo apt install ./arclet-studio_0.1.1_amd64.deb`.
- **Виправлено для Windows:** SDK не встановлювався, а ігри не збирались, якщо папка чи ім'я користувача написані не латиницею.
- Якщо гра не збирається, консоль показує помилки компілятора з файлом і рядком.
- Ярлики, нормальне видалення та іконка Arclet. Якщо ставити поверх старої версії, проєкти й налаштування лишаються.
- Наступні версії встановлюються в самій Studio, у «Налаштуваннях».

Програма поки без сертифіката Microsoft, тому SmartScreen може перепитати: «Докладніше» → «Однаково запустити». Звуку в симуляторі ще немає. Архіви `desktop-*` потрібні лише для оновлень, завантажувати їх не треба.
