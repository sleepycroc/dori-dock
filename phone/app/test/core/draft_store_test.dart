import 'package:dori_dock/core/draft_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const source = (profile: 'work', thread: null);
  const target = (profile: 'work', thread: 'voice');
  late DraftStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'dori_dock.draft.work.new': 'follow up',
    });
    store = DraftStore(await SharedPreferences.getInstance());
  });

  test('clearIfUnchanged removes only an exact match at the sent key', () async {
    await store.write(target, 'follow up');
    await store.clearIfUnchanged(source, 'follow up ');
    expect(store.read(source), 'follow up');
    await store.clearIfUnchanged(source, 'follow up');
    expect(store.read(source), isEmpty);
    expect(store.read(target), 'follow up');
  });

  test('moveIfUnchanged moves a matching draft into an empty thread', () async {
    await store.moveIfUnchanged(source, target, 'follow up');
    expect(store.read(target), 'follow up');
    expect(store.read(source), isEmpty);
  });

  test('a destination conflict preserves both drafts', () async {
    await store.write(target, 'existing reply');
    await store.moveIfUnchanged(source, target, 'follow up');
    expect(store.read(target), 'existing reply');
    expect(store.read(source), 'follow up');
  });

  test('moveIfUnchanged does not copy a stale source', () async {
    await store.moveIfUnchanged(source, target, 'older');
    expect(store.read(target), isEmpty);
    expect(store.read(source), 'follow up');
  });

  test('an edit during the destination write survives source cleanup', () async {
    final moving = store.moveIfUnchanged(source, target, 'follow up');
    await store.write(source, 'next conversation');
    await moving;
    expect(store.read(target), 'follow up');
    expect(store.read(source), 'next conversation');
  });
}
