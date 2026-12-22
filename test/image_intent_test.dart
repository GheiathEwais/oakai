import 'package:flutter_test/flutter_test.dart';
import 'package:oakai/image_intent.dart';

void main() {
  test('plain picture requests go to the image model', () {
    for (final t in [
      'Draw a fox reading a book',
      'generate an image of a castle at dusk',
      'Create a watercolor painting of Lisbon',
      'make me a logo for my bakery',
      'Please design a minimalist poster for a jazz night',
      'Can you sketch a cat',
      'Make 3 stickers of happy plants',
    ]) {
      expect(wantsImage(t), isTrue, reason: t);
    }
  });

  test('questions and text tasks stay with chat', () {
    for (final t in [
      'What is in this image?',
      'Describe this photo',
      'Write a prompt for an image of a castle',
      'Create a list of picture book ideas',
      'make a plan for my trip',
      'Generate a summary of this document',
      'How do I draw better?',
      'Create a caption for this picture',
      '',
    ]) {
      expect(wantsImage(t), isFalse, reason: t);
    }
  });
}
