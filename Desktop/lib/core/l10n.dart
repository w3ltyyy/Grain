import 'dart:ui' show PlatformDispatcher;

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

/// Translated string: Russian is the key, English the value.
String tr(String ru) {
  if (L10n.isRu) return ru;
  return _en[ru] ?? ru;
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
};
