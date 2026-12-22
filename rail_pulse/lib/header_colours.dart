import 'package:flutter/painting.dart';

/// A colour the user can pick for the home page's top tile (More screen).
class HeaderColour {
  const HeaderColour(this.id, this.start, this.end);
  final String id;
  final Color start, end;

  /// The tile's two gradient colours; deeper in the dark theme.
  List<Color> colours(bool dark) =>
      dark ? [Color.lerp(start, _black, .4)!, Color.lerp(end, _black, .55)!] : [start, end];

  /// The logo's tile: a deeper shade of the same colour, with a white train.
  Color logo(bool dark) => Color.lerp(start, _black, dark ? .55 : .3)!;
}

const _black = Color(0xFF000000);

/// The first is the default and the app's original look.
const headerColours = [
  HeaderColour('blue', Color(0xFF405F90), Color(0xFF5A5981)),
  HeaderColour('green', Color(0xFF11695A), Color(0xFF2A8C6E)),
  HeaderColour('sky', Color(0xFF0277BD), Color(0xFF2B9FD6)),
  HeaderColour('purple', Color(0xFF5B3E96), Color(0xFF8E5BB5)),
  HeaderColour('pink', Color(0xFFB0306A), Color(0xFFDB5F8C)),
  HeaderColour('red', Color(0xFFA4262C), Color(0xFFD2453F)),
  HeaderColour('orange', Color(0xFFC2410C), Color(0xFFE07B39)),
  HeaderColour('brown', Color(0xFF6D4C41), Color(0xFF9C7B6E)),
  HeaderColour('black', Color(0xFF1F1F1F), Color(0xFF4A4A4A)),
];
