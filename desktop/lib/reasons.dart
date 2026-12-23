/// Why Core refused something, in Ukrainian. Core speaks English; what is not here
/// is shown as it came. tests/test_reasons.py keeps the left side equal to Core.
const reasons = {
  // Files
  'already exists': 'уже існує',
  '{0} already exists': '{0} уже існує',
  'used by {0}': 'це ще потрібно: {0}',
  'used by the asset {0}': 'це ще потрібно асету {0}',
  'the game starts with this scene':
      'з цієї сцени починається гра. Спершу вибери іншу стартову',
  'every game needs this file': 'без цього файлу гри не буває',
  'Studio keeps this file': 'цей файл веде сама Studio',
  'no such file': 'такого файлу немає',
  'no folder {0}': 'немає папки {0}',
  'expected a path in the project': 'потрібен шлях усередині проєкту',
  'expected a new path in the project': 'вкажи новий шлях усередині проєкту',
  'a folder cannot go into itself': 'папку не можна покласти в саму себе',
  'a folder cannot be duplicated': 'папку не можна дублювати',
  'two files cannot have one name': 'два файли не можуть мати одну назву',
  'use Latin letters, digits, _ and -':
      'у назві можна латинські літери, цифри, _ і -',
  'keep the file type': 'розширення файлу треба лишити',
  'scenes belong to the scenes folder': 'сцени лежать у папці scenes',
  'scripts belong to the scripts folder': 'скрипти лежать у папці scripts',
  '{0} belong to the {1} folder': '{0} лежать у папці {1}',
  'a scene name starts with a letter': 'назва сцени починається з літери',
  'not part of the game sources': 'це не частина гри',
  'not a source file of the game': 'такий файл не може бути частиною гри',
  'not a game asset': 'гра не вміє такі асети',
  'larger than 4 MiB': 'файл більший за 4 МіБ',
  'no such deleted file': 'цього видаленого файлу вже немає',
  'it was deleted from another project': 'це видалено з іншого проєкту',
  'files changed on disk; reopen the project':
      'файли змінились на диску. Відкрий проєкт знову',
  'save or discard the scene changes first':
      'спершу збережи або скасуй зміни у сцені',
  'the scenes still need it: {0}': 'це ще потрібно сценам: {0}',
  'repair the scenes first': 'спершу виправ помилку у сценах',
  'empty history': 'немає чого скасовувати',
  'was changed outside this editor': 'файл змінили поза цим редактором',
  'was deleted outside this editor': 'файл видалили поза цим редактором',
  // Scenes
  'cannot move into itself': 'обʼєкт не можна покласти в самого себе',
  'cannot undo creation': 'створення цього файлу не скасувати',
  'changed in another editor': 'це змінили в іншому редакторі',
  'nesting cycle': 'обʼєкти вкладені по колу',
  'prefab nesting cycle': 'префаби вкладені по колу',
  'only an object of a scene can become a prefab':
      'префабом стає лише обʼєкт сцени',
  'an instance inside links to an object outside':
      'усередині є посилання на обʼєкт, який лишається зовні',
  '{0} links to an object of this scene':
      '{0} посилається на обʼєкт цієї сцени',
  '{0} belongs to a scene, not to a prefab':
      '{0} може бути лише у сцені, не у префабі',
  'only one {0} per object': 'в обʼєкта може бути лише один {0}',
  'only one {0} per scene': 'у сцені може бути лише один {0}',
  'only one of Body and Path per object':
      'в обʼєкта може бути або Body, або Path',
  'only one of Sprite, Tiles, Animation and Shape per object':
      'в обʼєкта може бути щось одне: Sprite, Tiles, Animation або Shape',
  'objects of the game use this number': 'це число ще потрібне обʼєктам гри',
  'the game already has this number': 'таке число у грі вже є',
  'the picture has {0} frames, from 0': 'у картинці {0} кадрів, рахуючи від 0',
  'a touch needs a Box or a Box3D: the area of the object':
      'щоб помічати дотик, обʼєкту потрібна «Область»',
  'a press needs a Button': 'щоб помічати натискання, потрібна «Кнопка»',
  'a wall needs a Body': 'щоб помічати стіни, потрібен «Рух»',
  'choose a button': 'вибери кнопку',
  'choose a number of the game': 'вибери число гри',
  'choose an object': 'вибери обʼєкт',
  'only a touch has another object': 'інший обʼєкт є лише в дотику',
  '{0} is in 3D, and the scene has no Camera3D to see it with':
      '{0} стоїть у 3D, а 3D-камери у сцені немає',
  '{0}: {1} has no {2}': '{0}: у {1} немає {2}',
  'unknown component {0}: a Button opens a scene by itself; for a key use a Script with world.go':
      '{0} більше немає. Сцену відкриває «Кнопка», а для клавіші потрібен скрипт із world.go',
  'unknown component {0}: use a Box and a Script that calls world.go when it is touched':
      '{0} більше немає. Візьми «Область» і скрипт, який на дотик викликає world.go',
  'unknown component {0}: delete it: the script that opens the scene names the object to appear at':
      '{0} більше немає, просто видали. Де зʼявитися герою, каже скрипт, що відкриває сцену',
  'unknown component {0}: use an Event with the action remove':
      '{0} більше немає. Візьми «Подію» з дією «Прибрати»',
  'unknown component {0}: use an Event with the action add or set':
      '{0} більше немає. Візьми «Подію» з дією «Додати до числа»',
  'unknown component {0}: use an Event for a number, or the number inside another Event':
      '{0} більше немає. Візьми «Подію» на число або умову всередині іншої події',
  'unknown component {0}: use an Event with the action spawn':
      '{0} більше немає. Візьми «Подію» з дією «Створити обʼєкт»',
  'unknown component {0}: use an Event with the action play':
      '{0} більше немає. Візьми «Подію» з дією «Грати звук»',
  'unknown component {0}: delete it or use another one':
      'ця Studio не знає компонента {0}. Видали його або візьми інший',
  '{0} has other fields now: delete it and add it again. Unknown: {1}. Missing: {2}':
      'у {0} тепер інші поля. Видали його й додай знову',
  'wasm is on exactly when the game has server code':
      'код сервера вибирають разом із кімнатами',
  'rooms need relay or server code':
      'кімнатам потрібен обмін повідомленнями або код сервера',
  'expected a C++ file in the server folder':
      'потрібен файл C++ у папці server',
  'expected site names': 'вкажи назви сайтів',
  'unknown script': 'такого скрипта немає',
  // Assets
  'use Latin letters, digits and _; a C++ word is not a name':
      'у назві можна латинські літери, цифри й _, але не слова C++',
  'the original file is not there': 'початкового файлу вже немає',
  'the font has no glyphs': 'у шрифті немає символів',
  'expected width and height': 'потрібні ширина й висота',
  'invalid value': 'таке значення не підходить',
  // Projects and sessions
  'This folder already exists': 'Така папка вже є',
  'Choose an existing parent folder': 'Вибери папку, яка вже існує',
  'Choose a color or mono display, or both':
      'Вибери кольоровий екран, монохромний або обидва',
  'Install a compatible SDK first': 'Спершу встанови сумісний SDK',
  'Cancel the active operation first': 'Спершу зупини те, що зараз працює',
  'Save the scenes first': 'Спершу збережи сцени',
  'Recover or discard the autosave before editing':
      'Спершу віднови або відкинь автозбереження',
  'Install the emulator first': 'Спершу встанови емулятор',
  'Another editor is writing this project':
      'Цей проєкт зараз записує інший редактор',
  'no longer in the scene': 'цього обʼєкта вже немає у сцені',
  // Builds
  'Compilation failed. Check the SDK, toolchain and game sources.':
      'Гра не зібралась. Причина в «Консолі».',
  'Session failed': 'Не вдалося запустити гру',
};

/// Parts of Core's messages that name a parameter and tell a person nothing.
const _inside = {
  'path', 'folder', 'to', 'name', 'trash', 'project', 'kind', 'file', 'source',
  'text', 'id', 'value', 'undo', 'redo', 'scene', 'scenes', 'slot', 'object', //
};

final _known = [
  for (final e in reasons.entries)
    (
      RegExp(
        '^(?:([^:]+): )?${RegExp.escape(e.key).replaceAll(RegExp(r'\\\{\d\\\}'), '(.+)')}\$',
      ),
      e.value,
    ),
];

/// [text] of Core as the window says it.
String explain(String text, String language) {
  if (language != 'uk') return text;
  for (final (pattern, words) in _known) {
    final match = pattern.firstMatch(text);
    if (match == null) continue;
    var said = words;
    for (var i = 2; i <= match.groupCount; i++) {
      said = said.replaceAll('{${i - 2}}', match[i]!.replaceAll(' in ', ' у '));
    }
    final where = match[1];
    return where == null || _inside.contains(where) ? said : '$where: $said';
  }
  return text;
}
