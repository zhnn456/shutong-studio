import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/desktop/widgets/sidebar/sidebar.dart';
import 'package:reveric/shared/localization/locale_keys.dart';
import 'package:reveric/shared/models/content_kind.dart';

void main() {
  test('screenplay rail places Short Drama Reference below Overview while novel rail stays untouched', () {
    final novelGroups = railGroupLabelKeysFor(contentKindNovel);
    expect(novelGroups.first, [LocaleKeys.workspaceOverview]);

    final screenplayGroups = railGroupLabelKeysFor(contentKindScreenplay);
    expect(screenplayGroups.first, [
      LocaleKeys.workspaceOverview,
      LocaleKeys.workspaceSidebarShortDramaReference,
    ]);
  });
}
