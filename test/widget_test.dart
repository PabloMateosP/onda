import 'package:flutter_test/flutter_test.dart';
import 'package:onda/app.dart';

void main() {
  test('OndaApp se puede instanciar', () {
    const app = OndaApp();
    expect(app, isA<OndaApp>());
  });
}
