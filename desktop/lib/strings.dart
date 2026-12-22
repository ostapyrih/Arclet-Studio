import 'package:flutter/widgets.dart';

/// Every visible string, English first. Core diagnostics stay in English.
const strings = <String, (String, String)>{
  'projects': ('Projects', 'Проєкти'),
  'game': ('Game', 'Гра'),
  'services': ('Services', 'Сервіси'),
  'sdk': ('SDK', 'SDK'),
  'settings': ('Settings', 'Налаштування'),
  'project': ('Project', 'Проєкт'),
  'manager': ('Manager', 'Менеджер'),
  'files': ('Files', 'Файли'),
  'searchFiles': ('Search by name', 'Пошук за назвою'),
  'kind_all': ('All types', 'Усі типи'),
  'kind_folder': ('Folders', 'Папки'),
  'kind_scene': ('Scenes', 'Сцени'),
  'kind_prefab': ('Prefabs', 'Префаби'),
  'kind_script': ('Code', 'Код'),
  'kind_image': ('Images', 'Зображення'),
  'kind_sound': ('Sounds', 'Звуки'),
  'kind_text': ('Text and data', 'Текст і дані'),
  'kind_file': ('Other', 'Інше'),
  'noFiles': ('Nothing found', 'Нічого не знайдено'),
  'loading': ('Loading…', 'Завантажую…'),
  'pickFile': (
    'Choose a file to see what it holds.',
    'Вибери файл, щоб побачити його вміст.',
  ),
  'noPreview': ('No preview', 'Немає перегляду'),
  'openOutside': ('Open in another program', 'Відкрити в іншій програмі'),
  'startScene': ('start', 'стартова'),
  'objects': ('Objects: {0}', 'Обʼєкти: {0}'),
  'add': ('Add', 'Додати'),
  'new_folder': ('New folder', 'Нова папка'),
  'new_scene': ('New scene', 'Нова сцена'),
  'new_script': ('New script', 'Новий скрипт'),
  'new_asset': ('Import a file', 'Імпортувати файл'),
  'name': ('Name', 'Назва'),
  'entryHint': (
    'Goes to {0}. Latin letters, digits, _ and -.',
    'Буде в {0}. Латинські літери, цифри, _ і -.',
  ),
  'template': ('Start with', 'Почати з'),
  'template_2d': ('Empty 2D game', 'Порожня 2D-гра'),
  'template_2d_hint': (
    'One scene with one sprite.',
    'Одна сцена з одним спрайтом.',
  ),
  'template_platformer': ('Platformer', 'Платформер'),
  'template_platformer_hint': (
    'Two levels, jumping, coins and a flag.',
    'Два рівні, стрибки, монети й прапор.',
  ),
  'template_code': ('My own code', 'Власний код'),
  'template_code_hint': (
    'One C++ file without scenes.',
    'Один файл C++ без сцен.',
  ),
  'templateSdk': (
    'SDK {0} has no scenes. Choose a newer one or your own code.',
    'SDK {0} не має сцен. Вибери новіший або власний код.',
  ),
  'displays': ('Screens', 'Екрани'),
  'display_color': ('Color', 'Кольоровий'),
  'display_mono': ('Mono', 'Монохромний'),
  'showManager': ('Show the manager', 'Показати менеджер'),
  'openNow': ('Open', 'Відкрито'),
  'notProject': (
    'No game.json in {0}. Choose the folder of a game.',
    'У {0} немає game.json. Вибери папку гри.',
  ),
  'builds': ('Server builds', 'Збірки на сервері'),
  'buildsVersion': ('Version {0}', 'Версія {0}'),
  'buildsNone': (
    'Version {0} has not been uploaded. Run: arclet upload .',
    'Версію {0} ще не завантажено. Виконай: arclet upload .',
  ),
  'buildsChanged': (
    'The sources here differ from the uploaded ones. Raise the version in game.json before the next upload.',
    'Сорси тут відрізняються від завантажених. Перед наступним завантаженням підніми версію в game.json.',
  ),
  'buildsSignIn': (
    'Sign in to see how the server builds this game for each console.',
    'Увійди, щоб бачити, як сервер збирає цю гру для кожної консолі.',
  ),
  'signIn': ('Sign in to Arclet ID', 'Увійти в Arclet ID'),
  'signOut': ('Sign out', 'Вийти'),
  'enterCode': (
    'Open the page and enter this code:',
    'Відкрий сторінку й введи цей код:',
  ),
  'openPage': ('Open the page', 'Відкрити сторінку'),
  'openConsole': ('Open in Developer Console', 'Відкрити в Developer Console'),
  'queued': ('Queued', 'У черзі'),
  'building': ('Building', 'Збирається'),
  'built': ('Built, {0} bytes', 'Зібрано, {0} Б'),
  'buildFailed': ('Failed', 'Не зібрано'),
  'refresh': ('Refresh', 'Оновити'),
  'sdkVersion': ('SDK version', 'Версія SDK'),
  'sdkMore': (
    'Install other versions in the manager.',
    'Інші версії встановлюй у менеджері.',
  ),
  'newGame': ('New game', 'Нова гра'),
  'openProject': ('Open project', 'Відкрити проєкт'),
  'openHint': (
    'Create a game or open a folder with game.json.',
    'Створи гру або відкрий папку з game.json.',
  ),
  'recent': ('Recent', 'Нещодавні'),
  'missingFolder': ('Folder not found', 'Папку не знайдено'),
  'forget': ('Remove from list', 'Прибрати зі списку'),
  'folder': ('Folder', 'Папка'),
  'choose': ('Choose…', 'Вибрати…'),
  'gameId': ('Game ID', 'ID гри'),
  'gameIdHint': (
    '1–27 lowercase letters, digits, _ or -. Also the folder name.',
    '1–27 малих латинських літер, цифр, _ або -. Це й назва папки.',
  ),
  'title': ('Title', 'Назва'),
  'create': ('Create', 'Створити'),
  'cancel': ('Cancel', 'Скасувати'),
  'close': ('Close', 'Закрити'),
  'run': ('Run', 'Запустити'),
  'stop': ('Stop', 'Зупинити'),
  'player': ('Player {0}', 'Гравець {0}'),
  'onePlayer': ('1 player', '1 гравець'),
  'twoPlayers': ('2 players', '2 гравці'),
  'console': ('Console', 'Консоль'),
  'fullConsole': ('Show full console', 'Уся консоль'),
  'clearConsole': ('Clear console', 'Очистити консоль'),
  'telemetry': ('Telemetry', 'Телеметрія'),
  'dockLeft': ('Dock left', 'Перенести ліворуч'),
  'dockRight': ('Dock right', 'Перенести праворуч'),
  'frameRate': ('Frame rate', 'Частота кадрів'),
  'frameInterval': ('Frame interval', 'Інтервал кадрів'),
  'hundredFrames': ('100 frames', '100 кадрів'),
  'now': ('Now', 'Зараз'),
  'frameDelivery': ('Frame delivery', 'Доставка кадрів'),
  'latestFrame': ('Latest frame', 'Останній кадр'),
  'skipped': ('Skipped by viewer', 'Пропущено у вікні'),
  'input': ('Input', 'Керування'),
  'controls': (
    '←↑↓→  Move      Z  A      X  B',
    '←↑↓→  Рух      Z  A      X  B',
  ),
  'connecting': ('Connecting', 'Підключення'),
  'ready': ('Ready', 'Готово'),
  'preparing': ('Preparing', 'Підготовка'),
  'compiling': ('Compiling', 'Компіляція'),
  'running': ('Running', 'Гра працює'),
  'stopping': ('Stopping', 'Зупинка'),
  'error': ('Error', 'Помилка'),
  'offline': ('Core stopped', 'Core зупинився'),
  'logConnected': ('Studio Core {0} connected', 'Studio Core {0} підключено'),
  'logOpened': ('Opened {0}, SDK {1}', 'Відкрито {0}, SDK {1}'),
  'logBuilding': ('Building the simulator, {0}', 'Збираю симулятор, {0}'),
  'logStarted': ('Session {0} started', 'Сесію {0} запущено'),
  'logClosed': ('Session closed', 'Сесію завершено'),
  'logInstalling': ('Installing SDK {0}', 'Встановлюю SDK {0}'),
  'logInstalled': ('SDK {0} installed', 'SDK {0} встановлено'),
  'logDisconnected': (
    'Studio Core stopped. Press Run to start it again.',
    'Studio Core зупинився. Натисни «Запустити», щоб підняти його знову.',
  ),
  'logReset': ('Local test data cleared', 'Локальні тестові дані очищено'),
  'installSdkTitle': ('Install SDK {0}?', 'Встановити SDK {0}?'),
  'installSdkText': (
    'This game needs it. It will be downloaded from Arclet-SDK releases. The version pinned by the project does not change.',
    'Він потрібен цій грі. Його буде завантажено з релізів Arclet-SDK. Версія, зафіксована в проєкті, не зміниться.',
  ),
  'sdkRequired': ('SDK {0} is required', 'Потрібен SDK {0}'),
  'installSdk': ('Install SDK', 'Встановити SDK'),
  'install': ('Install', 'Встановити'),
  'installing': ('Installing…', 'Встановлюю…'),
  'installed': ('Installed', 'Встановлено'),
  'available': ('Available', 'Доступний'),
  'incompatible': ('Not for this Core', 'Не для цього Core'),
  'useSdkTitle': ('Switch to SDK {0}?', 'Перейти на SDK {0}?'),
  'useSdkText': (
    'The version in game.json will change after a check.',
    'Після перевірки версія в game.json зміниться.',
  ),
  'switchSdk': ('Switch', 'Перейти'),
  'needSdk': (
    'Install a compatible SDK first.',
    'Спершу встанови сумісний SDK.',
  ),
  'sdkShared': (
    'Versions are kept side by side and shared with the arclet CLI.',
    'Версії зберігаються поруч і спільні з CLI arclet.',
  ),
  'tools': ('Build tools', 'Інструменти збірки'),
  'compilerOk': ('C++ compiler found: {0}', 'Компілятор C++ знайдено: {0}'),
  'compilerMissing': (
    'C++ compiler not found: {0}. Games cannot run without it.',
    'Компілятор C++ не знайдено: {0}. Без нього ігри не запустяться.',
  ),
  'compilerWindows': (
    'The compiler comes with the installer. Download ArcletStudio-Setup from the releases page and run it: projects and settings stay.',
    'Компілятор іде разом з інсталятором. Завантаж ArcletStudio-Setup зі сторінки релізів і запусти: проєкти й налаштування лишаться.',
  ),
  'compilerLinux': (
    'Run "sudo apt install g++ zlib1g-dev", or install the same packages of your system, then check again.',
    'Виконай «sudo apt install g++ zlib1g-dev» або встанови ці пакети своєї системи, тоді перевір ще раз.',
  ),
  'runtimeOk': (
    'Server Runtime tools found',
    'Інструменти Server Runtime знайдено',
  ),
  'runtimeMissing': (
    'Only for games with server code: {0} not found',
    'Лише для ігор із серверним кодом: не знайдено {0}',
  ),
  'checkAgain': ('Check again', 'Перевірити ще раз'),
  'servicesNone': (
    'This game declares no services.',
    'Ця гра не використовує сервісів.',
  ),
  'servicesEmpty': (
    'Requests appear here while the game runs.',
    'Запити зʼявляться тут, коли гра працюватиме.',
  ),
  'nothingFound': ('No matching requests', 'Немає таких запитів'),
  'addPlayer': ('+ Player', '+ Гравець'),
  'resetData': ('Reset data', 'Скинути дані'),
  'resetTitle': ('Reset Local data?', 'Скинути локальні дані?'),
  'resetText': (
    'Local saves and service records of all test players will be deleted. Real accounts are not affected.',
    'Локальні збереження й записи сервісів усіх тестових гравців буде видалено. Справжніх акаунтів це не зачепить.',
  ),
  'allPlayers': ('All players', 'Усі гравці'),
  'allServices': ('All services', 'Усі сервіси'),
  'allResults': ('All results', 'Усі результати'),
  'succeeded': ('Succeeded', 'Успішні'),
  'failed': ('Failed', 'З помилкою'),
  'details': ('Details', 'Деталі'),
  'selectRequest': ('Select a request', 'Вибери запит'),
  'pending': ('pending', 'виконується'),
  'language': ('Language', 'Мова'),
  'system': ('System', 'Системна'),
  'theme': ('Theme', 'Тема'),
  'dark': ('Dark', 'Темна'),
  'light': ('Light', 'Світла'),
  'shortcuts': ('Keyboard shortcuts', 'Гарячі клавіші'),
  'toggleConsole': ('Show or hide the console', 'Показати чи сховати консоль'),
  'toggleTelemetry': (
    'Show or hide telemetry',
    'Показати чи сховати телеметрію',
  ),
  'switchPage': ('Switch page', 'Перейти на сторінку'),
  'updates': ('Software updates', 'Оновлення'),
  'installedVersion': ('Installed {0}', 'Встановлено {0}'),
  'availableVersion': ('Available {0} · {1} MiB', 'Доступна {0} · {1} МіБ'),
  'updAlone': (
    'Compatible with the installed pair',
    'Сумісна зі встановленою парою',
  ),
  'updBoth': (
    'Must be installed together with the other update.',
    'Треба встановити разом з іншим оновленням.',
  ),
  'updNone': ('No compatible pair available.', 'Сумісної пари ще немає.'),
  'updateOne': ('Update {0}', 'Оновити {0}'),
  'updateBoth': ('Update both', 'Оновити обидва'),
  'checkNow': ('Check now', 'Перевірити зараз'),
  'updExternal': (
    'External Core selected. Updates are disabled.',
    'Вибрано зовнішній Core. Оновлення вимкнено.',
  ),
  'updPreview': (
    'This preview has no trusted update channel.',
    'Ця тестова збірка не має каналу оновлень.',
  ),
  'updChecking': ('Checking stable releases…', 'Перевіряю релізи…'),
  'updCurrent': ('Up to date', 'Встановлено останні версії'),
  'updCheckFailed': (
    'Check failed. The installed versions remain available.',
    'Перевірити не вдалося. Встановлені версії працюють далі.',
  ),
  'updDownloading': ('Downloading and verifying…', 'Завантажую й перевіряю…'),
  'updWaiting': (
    'Verified. Close these projects, and the update installs itself:',
    'Перевірено. Закрий ці проєкти, і оновлення встановиться саме:',
  ),
  'updBusy': (
    'Verified. Waiting for the current task to finish…',
    'Перевірено. Чекаю, поки завершиться поточна дія…',
  ),
  'updDone': ('Core updated.', 'Core оновлено.'),
  'updFailed': (
    'Update failed. Previous versions retained.',
    'Оновити не вдалося. Попередні версії залишено.',
  ),
};

String translate(String language, String key, [List<Object> args = const []]) {
  final pair = strings[key]!;
  var text = language == 'uk' ? pair.$2 : pair.$1;
  for (var i = 0; i < args.length; i++) {
    text = text.replaceAll('{$i}', '${args[i]}');
  }
  return text;
}

class Language extends InheritedWidget {
  final String code;
  const Language({super.key, required this.code, required super.child});
  @override
  bool updateShouldNotify(Language oldWidget) => oldWidget.code != code;
}

extension Translate on BuildContext {
  String t(String key, [List<Object> args = const []]) => translate(
    dependOnInheritedWidgetOfExactType<Language>()?.code ?? 'en',
    key,
    args,
  );
}
