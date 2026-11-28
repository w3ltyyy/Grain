import 'dart:ui' show PlatformDispatcher;

import 'apple_strings.g.dart';

/// Interface language. Russian is the source language, like in the Apple
/// apps; English is the translation. Chosen once from the system locale.
enum Lang { ru, en }

class L10n {
  /// `?lang=ru` in the address overrides the system language (web preview).
  static Lang lang = switch (Uri.base.queryParameters['lang']) {
    'ru' => Lang.ru,
    'en' => Lang.en,
    _ => PlatformDispatcher.instance.locale.languageCode == 'ru' ? Lang.ru : Lang.en,
  };

  static bool get isRu => lang == Lang.ru;

  static Lang get systemLang => PlatformDispatcher.instance.locale.languageCode == 'ru' ? Lang.ru : Lang.en;

  /// TMDB language for catalog requests.
  static String get tmdbLanguage => isRu ? 'ru-RU' : 'en-US';

  /// Two-letter region for "Where to watch".
  static String get region {
    final country = PlatformDispatcher.instance.locale.countryCode;
    if (country != null && country.length == 2) return country.toUpperCase();
    return isRu ? 'RU' : 'US';
  }
}

/// "5 сезонов" / "5 seasons": Russian has three plural forms.
String plural(int n, String one, String few, String many, {required String en, required String enMany}) {
  if (!L10n.isRu) return '$n ${n == 1 ? en : enMany}';
  final mod10 = n % 10, mod100 = n % 100;
  final word = mod10 == 1 && mod100 != 11
      ? one
      : (mod10 >= 2 && mod10 <= 4 && (mod100 < 12 || mod100 > 14) ? few : many);
  return '$n $word';
}

/// Fills %s / %d in order, like Swift fills %@ / %lld:
/// `fmt(tr('Сезон %d · Серия %d'), [1, 3])`.
String fmt(String template, List<Object> args) {
  var i = 0;
  return template.replaceAllMapped(RegExp('%[sd]'), (m) => i < args.length ? '${args[i++]}' : m[0]!);
}

/// Translated string: Russian is the key. The texts come from the Apple
/// apps' catalog first (apple_strings.g.dart), so every platform says the
/// same; Desktop's own strings fill the rest.
String tr(String ru) {
  if (L10n.isRu) return appleRu[ru] ?? ru;
  return appleEn[ru] ?? _en[ru] ?? ru;
}

const _en = <String, String>{
  'Главная': 'Home',
  'Поиск': 'Search',
  'Профиль': 'Profile',
  'Настройки': 'Settings',
  'Смотреть': 'Watch',
  'Подробнее': 'Details',
  'Буду смотреть': 'Watchlist',
  'Убрать из «Буду смотреть»': 'Remove from Watchlist',
  'Фильм': 'Movie',
  'Сериал': 'Series',
  'Всё': 'All',
  'Фильмы': 'Movies',
  'Сериалы': 'Series',
  'Фильтры': 'Filters',
  'Все': 'All',
  'в трендах недели': 'trending this week',
  'Топ-10 сегодня': 'Top 10 today',
  'Популярные фильмы': 'Popular movies',
  'Популярные сериалы': 'Popular series',
  'Лучшие фильмы всех времён': 'Best movies of all time',
  'Лучшие сериалы': 'Best series',
  'Сейчас в кино': 'In theaters',
  'Сейчас выходят': 'Airing now',
  'Жанры': 'Genres',
  'Боевики': 'Action',
  'Комедии': 'Comedy',
  'Фантастика': 'Sci-Fi',
  'Ужасы': 'Horror',
  'Триллеры': 'Thrillers',
  'Драмы': 'Drama',
  'Мультфильмы': 'Animation',
  'Криминал': 'Crime',
  'Мелодрамы': 'Romance',
  'Приключения': 'Adventure',
  'Документальное': 'Documentary',
  'Выбрать перевод и качество': 'Choose audio and quality',
  'Ещё': 'More',
  'Свернуть': 'Less',
  'В ролях': 'Cast',
  'Похожее': 'More like this',
  'Где посмотреть': 'Where to watch',
  'Кадры и трейлеры': 'Stills and trailers',
  'Трейлер': 'Trailer',
  'бюджет': 'budget',
  'собрал в прокате': 'box office',
  'окупился': 'returned',
  'Подписка': 'Subscription',
  'Бесплатно': 'Free',
  'Аренда': 'Rent',
  'Покупка': 'Buy',
  'Сезоны': 'Seasons',
  'сезон': 'season',
  'Сезон': 'Season',
  'Серия': 'Episode',
  'серий': 'episodes',
  'Сейчас ищут': 'Trending searches',
  'Фильмы, сериалы, актёры': 'Movies, series, people',
  'Ничего не нашлось': 'Nothing found',
  'Попробуйте другое название или год': 'Try another title or a year',
  'Показаны результаты для «%s»': 'Showing results for “%s”',
  'Люди': 'People',
  'Каталог не отвечает': 'The catalog is not responding',
  'Проверьте интернет и попробуйте ещё раз': 'Check your connection and try again',
  'Повторить': 'Retry',
  'Не задан ключ каталога': 'Catalog key is missing',
  'Скоро': 'Soon',
  'Плеер появится в следующей версии': 'The player is coming in the next version',
  'История, списки и зрители появятся здесь': 'History, lists and profiles will appear here',
  'ч': 'h',
  'мин': 'min',
  'млн': 'M',
  'млрд': 'B',
  'тыс.': 'K',
  'Назад': 'Back',
  'Предыдущий': 'Previous',
  'Следующий': 'Next',
  'Боевик': 'Action',
  'Экшен': 'Action',
  'Мультфильм': 'Animation',
  'Комедия': 'Comedy',
  'Документальный': 'Documentary',
  'Драма': 'Drama',
  'Семейный': 'Family',
  'Фэнтези': 'Fantasy',
  'История': 'History',
  'Музыка': 'Music',
  'Детектив': 'Mystery',
  'Мелодрама': 'Romance',
  'Триллер': 'Thriller',
  'Военный': 'War',
  'Вестерн': 'Western',
  'Детский': 'Kids',
  'Реалити': 'Reality',
  'Ток-шоу': 'Talk show',
  'Мыльная опера': 'Soap',
  'Телефильм': 'TV movie',
  'Источники': 'Sources',
  'Синхронизация': 'Sync',
  'Библиотека': 'Library',
  'Просмотр': 'Watching',
  'Движок': 'Engine',
  'Состояние': 'Status',
  'Оформление': 'Appearance',
  'Язык': 'Language',
  'Приложение': 'App',
  'О приложении': 'About',
  'Не добавлены': 'None added',
  'Максимальный размер': 'Maximum size',
  'Без ограничений': 'No limit',
  'ГБ': 'GB',
  'МБ': 'MB',
  'мс': 'ms',
  'Работает': 'Running',
  'Запускается': 'Starting',
  'Не запустился': 'Failed to start',
  'Недоступен': 'Unavailable',
  'Запустится при просмотре': 'Starts when you watch',
  'Как в системе': 'System',
  'Новый источник': 'New source',
  'Адрес': 'Address',
  'Ключ доступа, если требуется': 'Access key, if required',
  'Добавить': 'Add',
  'Как добавить': 'How to add',
  'Проверяем': 'Checking',
  'Отвечает': 'Responding',
  'Не отвечает': 'Not responding',
  'Проверить': 'Check',
  'Удалить': 'Remove',
  'Закрыть': 'Close',
  'Отмена': 'Cancel',
  'Сайт': 'Website',
  'Ссылка скопирована': 'Link copied',
  'Grain не содержит и не распространяет материалы. Используйте источники и материалы, на которые у вас есть права.':
      'Grain does not host or distribute any content. Use sources and content you have the rights to.',
  'Раздачи тяжелее Grain сам не выбирает. Вручную их можно выбрать в «Перевод и качество».':
      'Grain will not pick heavier releases by itself. You can still choose them in “Audio and quality”.',
  'Кинотеатр для Windows и Linux: каталог, свои источники и встроенный торрент-движок. Открытый код, GPL-3.0.':
      'A cinema for Windows and Linux: catalog, your own sources and a built-in torrent engine. Open source, GPL-3.0.',
  'Откройте Jackett, скопируйте адрес из строки браузера (обычно http://адрес-компьютера:9117) и API Key в правом верхнем углу.':
      'Open Jackett, copy the address from the browser bar (usually http://computer-address:9117) and the API Key in the top right corner.',
  'В Prowlarr откройте индексатор → Torznab, скопируйте адрес вида http://адрес:9696/1/api и API Key из настроек.':
      'In Prowlarr open an indexer → Torznab, copy an address like http://address:9696/1/api and the API Key from Settings.',
  'Вставьте ссылку на дополнение — она заканчивается на manifest.json. Ключ не нужен.':
      'Paste the add-on link — it ends with manifest.json. No key needed.',
  'Вставьте адрес сервера JacRed. Ключ нужен, только если сервер закрытый.':
      'Paste the JacRed server address. A key is needed only for a private server.',
  'Источник не отвечает': 'The source is not responding',
  'Источник не принял ключ доступа': 'The source rejected the access key',
  'Источник ответил ошибкой': 'The source returned an error',
  'Источник вернул ответ в неизвестном формате': 'The source answered in an unknown format',
  'Некорректный адрес': 'Invalid address',
  'Неверный ключ доступа': 'Wrong access key',
  'Формат не распознан. Поддерживаются JacRed, Torznab и дополнения Stremio':
      'Format not recognized. JacRed, Torznab and Stremio add-ons are supported',
  'Адрес не отвечает': 'The address is not responding',
  'Дубляж': 'Dub',
  'Многоголосый': 'Multi-voice',
  'Авторский': 'Single voice',
  'Любительский': 'Amateur',
  'Оригинал': 'Original',
  'Озвучка не указана': 'Audio not specified',
  'Добавьте источник в настройках': 'Add a source in Settings',
  'Раздачи не нашлись': 'No releases found',
  'Раздачи не отвечают. Попробуйте позже или выберите другую': 'The releases are not responding. Try later or pick another one',
  'Встроенный движок недоступен в этой сборке': 'The built-in engine is not available in this build',
  'Движок не запустился': 'The engine failed to start',
  'Фильм открыт в %s': 'Opened in %s',
  'Видеоплеер не найден. Установите mpv или VLC, или откройте ссылку в своём плеере':
      'No video player found. Install mpv or VLC, or open the link in your player',
  'Встроенный плеер появится в следующей версии': 'The built-in player is coming in the next version',
  'Ищем раздачи': 'Searching releases',
  'Выбираем лучшую': 'Picking the best one',
  'Подключаемся': 'Connecting',
  'Набираем начало': 'Buffering',
  'Открыть ещё раз': 'Open again',
  'Скопировать ссылку': 'Copy link',
  'Перевод и качество': 'Audio and quality',
  'Лучшая': 'Best',
  'Серии': 'Episodes',
  'Под настроение': 'For the mood',
  'Уютный вечер': 'Cosy evening',
  'Адреналин': 'Adrenaline',
  'Мозговынос': 'Mind-benders',
  'Шедевры': 'Masterpieces',
  'Страшно': 'Scary',
  'Корейская волна': 'Korean wave',
  'Аниме': 'Anime',
  'Наше кино': 'Russian cinema',
  'Ностальгия 90-х': '90s nostalgia',
  'Фильм вечера': 'Film of the evening',
  'Что посмотреть?': 'What to watch?',
  'Крутим барабан…': 'Spinning…',
  'Не можете выбрать — доверьтесь барабану.': 'Can’t decide? Trust the drum.',
  'Крутить': 'Spin',
  'Открыть': 'Open',
  'Сегодня в трендах': 'Trending today',
  'Подборка': 'Selection',
  'Сбросить': 'Reset',
  'Показать': 'Show',
  'Что': 'What',
  'Годы': 'Years',
  'Рейтинг': 'Rating',
  'Страна': 'Country',
  'Сортировка': 'Sort',
  'Новинки': 'New',
  'Классика': 'Classics',
  'Россия': 'Russia',
  'США': 'USA',
  'Великобритания': 'UK',
  'Корея': 'Korea',
  'Япония': 'Japan',
  'Франция': 'France',
  'Испания': 'Spain',
  'Турция': 'Turkey',
  'Популярные': 'Popular',
  'С высоким рейтингом': 'Top rated',
  'Свежие': 'Latest',
  'Фильмы и сериалы': 'Movies and series',
  'Каталог не ответил': 'The catalog did not answer',
  'Ничего не нашлось. Попробуйте ослабить условия.': 'Nothing found. Try looser conditions.',
  'от': 'from',
  'Записи с экрана кинотеатра': 'Cam recordings',
  'Раздавать при просмотре': 'Share while watching',
  'Хранилище': 'Storage',
  'Кэш': 'Cache',
  'Очистить кэш': 'Clear cache',
  'Фрагменты для быстрого запуска и перемотки. Остановленный просмотр начинается с места без повторной загрузки.':
      'Pieces for a quick start and seeking. A stopped film resumes without loading again.',
  'Без ограничения': 'No limit',
  'Full HD, сериалы': 'Full HD, series',
  'Full HD, фильмы': 'Full HD, movies',
  'Не удалось воспроизвести видео': 'Could not play the video',
  'Открыть в другом плеере': 'Open in another player',
  'Видеоплеер не найден, ссылка скопирована': 'No video player found, link copied',
  'Озвучка и субтитры': 'Audio and subtitles',
  'Озвучка': 'Audio',
  'Субтитры': 'Subtitles',
  'Выключены': 'Off',
  'Во весь экран': 'Full screen',
  'Назад на 10 с': 'Back 10 s',
  'Вперёд на 10 с': 'Forward 10 s',
  'Скорость': 'Speed',
  'Дорожка': 'Track',
  'Русский': 'Russian',
  'Английский': 'English',
  'Украинский': 'Ukrainian',
  'Японский': 'Japanese',
  'Немецкий': 'German',
  'Французский': 'French',
  'Испанский': 'Spanish',
  'Продолжить': 'Continue',
  'Продолжить просмотр': 'Continue watching',
  'Осталось %s': '%s left',
  'Следующая серия': 'Next episode',
  'Сегодня': 'Today',
  'Вчера': 'Yesterday',
  'Имя': 'Name',
  'Зритель': 'Viewer',
  'Готово': 'Done',
  'Изменить имя': 'Change name',
  'Дневник': 'Diary',
  'История просмотра пуста': 'Your watch history is empty',
  'Найти фильм': 'Find a movie',
  'Статистика просмотра': 'Watching stats',
  'Появится после первого фильма или серии.': 'Appears after your first movie or episode.',
  'часов просмотра': 'hours watched',
  'минут просмотра': 'minutes watched',
  'Досмотрено': 'Finished',
  'Убрать из «Продолжить просмотр»': 'Remove from Continue watching',
  'Добавлено в «Буду смотреть»': 'Added to Watchlist',
  'Убрано из «Буду смотреть»': 'Removed from Watchlist',
};
