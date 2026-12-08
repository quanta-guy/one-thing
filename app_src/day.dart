// The day template and the categories.

/// Coloured like the wires in a three-phase panel: red, yellow, blue and green for earth.
enum Cat {
  work('Work', 0xFF1F5FD0, 0xFFFFFFFF),
  learn('Learn', 0xFFFFD60A, 0xFF17130A),
  train('Train', 0xFFD02626, 0xFFFFFFFF),
  life('Life', 0xFF187A42, 0xFFFFFFFF);

  const Cat(this.label, this.color, this.onColor);
  final String label;
  final int color, onColor;
}

class Block {
  Block(this.id, this.name, this.start, this.minutes, this.cat, {this.nudge = false});
  final String id, name;
  int start, minutes; // minutes after midnight, length
  final Cat cat;
  bool nudge;

  Map<String, dynamic> toJson() => {'id': id, 'start': start, 'minutes': minutes, 'nudge': nudge};
}

int _t(int h, [int m = 0]) => h * 60 + m;

/// Eight hours of work in five blocks, then training, then one block for learning and personal to-dos.
List<Block> defaultBlocks() => [
      Block('body', 'Get ready', _t(8, 30), 30, Cat.life),
      Block('w1', 'Work 1', _t(9), 120, Cat.work, nudge: true),
      Block('w2', 'Work 2', _t(11, 15), 105, Cat.work),
      Block('lunch', 'Lunch', _t(13), 30, Cat.life),
      Block('w3', 'Work 3', _t(13, 30), 105, Cat.work),
      Block('w4', 'Work 4', _t(15, 30), 75, Cat.work, nudge: true),
      Block('w5', 'Work 5', _t(16, 45), 75, Cat.work),
      Block('training', 'Training', _t(18), 60, Cat.train, nudge: true),
      Block('dinner', 'Shower and dinner', _t(19), 60, Cat.life),
      Block('learn', 'Learning and own things', _t(20), 90, Cat.learn, nudge: true),
      Block('mobility', 'Mobility', _t(21, 30), 15, Cat.train),
    ];

// Legacy deed values. The old world doubled them; construction gives those old units x5 builder minutes.
const fullDeed = 10, tinyDeed = 4, todoDeed = 5, topicDeed = 50, threePhaseDeed = 20;
