/// A query typed in the wrong keyboard layout: "штеукыеуддфк" is
/// "interstellar". Search tries this variant when the original finds nothing.
class KeyboardLayout {
  static const _latin = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`QWERTYUIOP{}ASDFGHJKL:\"ZXCVBNM<>~";
  static const _cyrillic = 'йцукенгшщзхъфывапролджэячсмитьбюёЙЦУКЕНГШЩЗХЪФЫВАПРОЛДЖЭЯЧСМИТЬБЮЁ';

  static final _toCyrillic = {for (var i = 0; i < _latin.length; i++) _latin[i]: _cyrillic[i]};
  static final _toLatin = {for (var i = 0; i < _cyrillic.length; i++) _cyrillic[i]: _latin[i]};

  static bool _isLetter(String c) => c.toLowerCase() != c.toUpperCase();

  /// The same keys in the other layout; null when the query does not look
  /// like a wrong-layout one (mixed alphabets or no letters).
  static String? swapped(String text) {
    final chars = text.split('');
    final letters = chars.where(_isLetter).toList();
    if (letters.isEmpty) return null;
    final isCyrillic = letters.every(_toLatin.containsKey);
    final isLatin = letters.every((c) => c.codeUnitAt(0) < 128);
    if (isCyrillic == isLatin) return null;
    final table = isCyrillic ? _toLatin : _toCyrillic;
    final result = chars.map((c) => table[c] ?? c).join();
    return result == text ? null : result;
  }
}
