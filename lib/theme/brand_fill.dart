import 'package:flutter/material.dart';

import 'qfli_tokens.dart';

/// Style for [IconButton.filled]: white icon on the solid brand green.
///
/// The Material default fills it with `ColorScheme.primary`, which this app
/// uses for readable green text. The icon button theme covers every variant,
/// so the filled one needs its colours at the call site. Disabled buttons keep
/// the Material greys.
ButtonStyle brandIconButtonStyle(BuildContext context) {
  final tokens = qfliTokens(context);
  WidgetStateProperty<Color?> enabled(Color color) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? null : color,
      );
  return ButtonStyle(
    backgroundColor: enabled(tokens.brand),
    foregroundColor: enabled(tokens.onBrand),
  );
}
