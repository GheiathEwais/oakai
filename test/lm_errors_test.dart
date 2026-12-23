import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/connections.dart';

OakError rejected(int status, String body, {bool pictures = true}) {
  try {
    Gateway.lmRejected(status, body, pictures: pictures);
  } on OakError catch (e) {
    return e;
  }
}

void main() {
  test('only an image error means the model has no vision', () {
    const noVision =
        '{"error":{"message":"Model does not support images. Please use a model that does."}}';
    expect(rejected(400, noVision).code, 'NO_VISION');
    expect(rejected(400, noVision, pictures: false).code, isNull);

    final length = rejected(400, '{"error":"The number of tokens exceeds the context length"}');
    expect(length.code, isNull);
    expect(length.message, contains('exceeds the context length'));
  });

  test('a rejected token keeps its specific advice', () {
    expect(rejected(401, '{"error":"no"}').message, contains('API token'));
    expect(rejected(500, 'oops').message, contains('500'));
  });
}
