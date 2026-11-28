import 'package:material_ui/material_ui.dart';

import '../core/l10n.dart';
import '../ui/widgets.dart';

/// Profile arrives with history, lists and viewers in a later stage.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.account_circle_outlined,
      title: tr('Профиль'),
      message: tr('История, списки и зрители появятся здесь'),
    );
  }
}
