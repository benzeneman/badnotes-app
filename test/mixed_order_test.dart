import 'package:badnotes/components/home/documents_grid.dart';
import 'package:badnotes/components/home/sort_button.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final entries = <GridEntry>[
    (name: 'Work', isFolder: true, time: DateTime(2026, 11, 3)),
    (name: 'apple pie', isFolder: false, time: DateTime(2026, 11, 5)),
    (name: 'College', isFolder: true, time: DateTime(2026, 11, 9)),
    (name: 'Diary', isFolder: false, time: DateTime(2026, 11, 1)),
    (name: 'Empty', isFolder: true, time: null),
  ];
  List<String> names(SortMetric sort) =>
      [for (final e in mixedOrder(entries, sort)) e.name];

  test('newest first mixes folders and notebooks by time', () {
    expect(names(.lastModifiedNewToOld), [
      'College', 'apple pie', 'Work', 'Diary', 'Empty',
    ]);
  });

  test('oldest first is the reverse, unknown times oldest', () {
    expect(names(.lastModifiedOldToNew), [
      'Empty', 'Diary', 'Work', 'apple pie', 'College',
    ]);
  });

  test('by name ignores case and type', () {
    expect(names(.nameAToZ), ['apple pie', 'College', 'Diary', 'Empty', 'Work']);
    expect(names(.nameZToA), ['Work', 'Empty', 'Diary', 'College', 'apple pie']);
  });

  test('a folder and a notebook with one name: the folder first', () {
    final same = <GridEntry>[
      (name: 'Maths', isFolder: false, time: null),
      (name: 'Maths', isFolder: true, time: null),
    ];
    expect(mixedOrder(same, .nameAToZ).first.isFolder, isTrue);
  });
}
