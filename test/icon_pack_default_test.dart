import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tu_expense_tracker/src/ui_shared/theme_controller.dart';
import 'package:tu_expense_tracker/src/ui_shared/theme_models.dart';

void main() {
  test('a fresh install starts on the outlined pack', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});

    expect(await ThemePrefs.instance.iconPack(), AppIconPack.outlined);
  });

  test('an existing install with no pack saved keeps its emojis', () async {
    // Someone upgrading has other settings saved but never picked a pack, so
    // they were on emojis, and their custom category emojis must stay.
    SharedPreferences.setMockInitialValues(<String, Object>{'theme.mode': 'dark'});

    expect(await ThemePrefs.instance.iconPack(), AppIconPack.emojis);
  });

  test('the choice is saved, so it does not change on a later launch', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{'theme.mode': 'dark'});
    await ThemePrefs.instance.iconPack();

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('theme.icon_pack'), 'emojis');
  });

  test('a saved pack wins', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'theme.mode': 'dark',
      'theme.icon_pack': 'outlined',
    });

    expect(await ThemePrefs.instance.iconPack(), AppIconPack.outlined);
  });
}
