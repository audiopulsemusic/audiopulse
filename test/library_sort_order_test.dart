import 'package:flutter_test/flutter_test.dart';

import 'package:audiopulse_flutter/views/home_view.dart';

void main() {
  test('compareLibraryLabels trie A..Z puis 0..9 puis symboles (#, etc.)', () {
    final items = [
      '#BDAY',
      '24K Magic',
      "100's",
      'Zebra',
      'Été',
      'Alpha',
      '(Intro)',
      '007',
    ];

    items.sort(HomeView.compareLibraryLabels);

    expect(items, [
      'Alpha',
      'Été',
      'Zebra',
      '007',
      "100's",
      '24K Magic',
      '#BDAY',
      '(Intro)',
    ]);
  });
}
