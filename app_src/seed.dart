// What a new install starts with. Examples only: change or remove everything in the app.
// To build with your own lists, copy this file to personal/seed.dart (git-ignored) and edit it there.

/// Monday of training week 1. Null means the next Monday after the first start.
final DateTime? seedPlanStart = null;

/// (topic, next small step, finish line). Order is priority: only the first one is active.
const seedTopics = [
  ('Accounting basics', 'Solve 10 double-entry bookkeeping problems', "Explain one company's profit, cash and debt on one page"),
  ('Python', 'Write a script that renames five files', 'A small tool you use every week'),
  ('Cooking', 'Cook one new dish', 'Five dishes without a recipe'),
  ('Spanish', 'Learn ten words for things on your desk', 'A five-minute chat with a real person'),
  ('Photography', 'Take ten pictures of one object', 'A series of eight photos you like'),
  ('Reading', 'Read and summarise one chapter', 'Three books finished'),
];

const seedTodos = [
  'Clear one shelf',
  'Book the dentist',
  'Back up your photos',
  'Call someone you miss',
  'Fix the thing that squeaks',
];

/// (work task, blocks it should take).
const seedWork = [
  ('Write the monthly report', 2),
  ('Answer the three oldest emails', 1),
  ('Prepare the team presentation', 2),
  ('Tidy the shared folder', 1),
  ('Plan next week', 1),
];
