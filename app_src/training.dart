// A 12-week home training plan, as data. General fitness advice, not medical advice.

typedef Item = ({String name, String dose, String rest, String why});

class Session {
  const Session(this.name, this.time, this.notes, this.items);
  final String name, time;
  final List<String> notes;
  final List<Item> items;
}

/// Monday to Sunday.
const weekPlan = ['a', 'intervals', 'easyWed', 'b', 'easyFri', 'sprints', 'rest'];
const hardSessions = {'a', 'b', 'intervals', 'sprints'};
const lastWeek = 12;
const testWeeks = [0, 4, 8, 12];

const recoveryRule = 'Slept badly, feel ill or still very sore? Ride easy today and do the hard session tomorrow.';
const painRule = 'If a joint hurts, not a muscle, swap that exercise for an easier version.';
const progressRule = 'Top of the rep range on every set? Add 2 to 3 kg to the backpack or move to a harder version: '
    'feet-elevated then archer push-ups, full then weighted pull-ups, tuck jumps, depth jumps.';

(String, String) phase(int week) => switch (week) {
      <= 0 => ('Baseline', 'Test on a fresh day after a warm-up. Week 1 starts on Monday.'),
      <= 4 => ('Foundation', 'Clean form. Stop 2 to 3 reps short of failure. About 40 soft, quiet landings per session.'),
      <= 8 => ('Build', 'Harder versions, more load. 60 to 80 landings per session, with single-leg hops added.'),
      <= 11 => (
          'Power',
          'Strength sets drop to 5 to 8 reps of the hardest version you can do cleanly. '
              'Add tuck jumps and 2 to 3 sets of 5 depth jumps. Stop when jump height drops.'
        ),
      _ => ('Deload and retest', 'Half the sets, same intensity. Repeat the tests on Thursday and Saturday.'),
    };

Item _i(String name, String dose, [String rest = '', String why = '']) => (name: name, dose: dose, rest: rest, why: why);

const _warmUp = 'Warm-up, 8 min: 3 min skipping or jogging on the spot, 10 leg swings each way per leg, 10 hip circles, '
    '10 arm circles each way, 10 glute bridges, 5 bodyweight squats.';
const _order = 'Jumps first, while your legs are fresh.';

final _a = [
  _i('Squat jump', '3 x 5', '90 s', 'Vertical power'),
  _i('Standing broad jump', '3 x 3', '90 s', 'Horizontal power for sprinting'),
  _i('Bulgarian split squat, backpack', '3 x 8 to 12 per leg', '90 s', 'Single-leg strength'),
  _i('Push-ups', '4 x 1 to 2 short of failure', '90 s', 'Chest, shoulders, triceps'),
  _i('Pull-ups (band-assisted or slow negatives)', '4 x max', '2 min', 'Back width, arms, grip'),
  _i('Pike push-ups', '3 x 6 to 12', '90 s', 'Shoulders'),
  _i('Single-leg Romanian deadlift, backpack', '3 x 10 per leg', '60 s', 'Hamstrings, balance'),
  _i('Single-leg calf raise on a step', '3 x 15 per leg', '45 s', 'Ankle stiffness for jumping'),
  _i('Plank', '3 x 45 s', '45 s', 'Core'),
];

final _b = [
  _i('Pogo hops (stiff ankles, quick contacts)', '3 x 20', '60 s', 'Reactive spring'),
  _i('Lateral bound, stick the landing', '3 x 4 per side', '60 s', 'Change of direction'),
  _i('Step or box jump onto a sturdy surface', '3 x 5', '90 s', 'Jump height, safe landing'),
  _i('Backpack squat', '3 x 12 to 20', '90 s', 'Leg strength'),
  _i('Inverted rows under a table, or band rows', '4 x 8 to 15', '90 s', 'Upper back, posture'),
  _i('Chair dips', '3 x 6 to 12', '90 s', 'Chest, triceps'),
  _i('Chin-ups (palms facing you)', '3 x max', '2 min', 'Biceps, lats'),
  _i('Band lateral raise', '3 x 15 to 20', '45 s', 'Broad shoulders'),
  _i('Nordic hamstring curl, lowering only', '3 x 4 to 6', '90 s', 'Hamstring injury prevention'),
  _i('Copenhagen side plank, knee on a chair', '3 x 20 s per side', '45 s', 'Groin injury prevention'),
  _i('Lying leg raises', '3 x 10 to 15', '45 s', 'Lower abs'),
];

final _mobility = [
  _i("World's greatest stretch", '5 per side', '', 'Hips, hamstrings, upper back'),
  _i('90/90 hip switches', '10 total', '', 'Hip rotation for kicking and cutting'),
  _i('Couch stretch (back knee against a wall)', '60 s per side', '', 'Hip flexors and quads'),
  _i('Deep squat hold, heels down', '60 s, build to 2 min', '', 'Ankles, hips'),
  _i('Hamstring floss on your back, leg raised', '10 per leg', '', 'Hamstrings'),
  _i('Open book, lying on your side', '8 per side', '', 'Upper back rotation'),
  _i('Doorway chest stretch', '45 s per side', '', 'Chest and rounded shoulders'),
  _i('Dead hang from the pull-up bar', '30 to 60 s', '', 'Shoulders, grip, spine'),
];

/// "3 x 5" becomes "2 x 5" in the deload week.
String halveSets(String dose) =>
    dose.replaceFirstMapped(RegExp(r'^(\d+) x'), (m) => '${(int.parse(m[1]!) + 1) ~/ 2} x');

List<Item> _strength(List<Item> items, int week) => week < lastWeek
    ? items
    : [for (final i in items) (name: i.name, dose: halveSets(i.dose), rest: i.rest, why: i.why)];

Session sessionFor(String key, int week) {
  switch (key) {
    case 'a':
      return Session('Strength and jumps A', '50 to 60 min', const [_warmUp, _order], _strength(_a, week));
    case 'b':
      return Session('Strength and jumps B', '50 to 60 min', const [_warmUp, _order], _strength(_b, week));
    case 'intervals':
      final minutes = week <= 2 ? 2 : 4, rounds = week >= lastWeek ? 2 : 4;
      return Session('Intervals: $rounds x $minutes min', '35 to 40 min', [
        if (week <= 2) 'Use the bike instead if your shins feel sore.',
      ], [
        _i('Easy jog', '10 min'),
        _i('Run hard, then walk or jog 3 min', '$rounds x $minutes min', '', 'You can say only a few words.'),
        _i('Cool down', '5 min'),
      ]);
    case 'sprints':
      final sets = week <= 4 ? 1 : (week <= 8 ? 2 : (week < lastWeek ? 3 : 2));
      return Session('Sprints and agility', '40 to 90 min', const ['A football game counts as this session.'], [
        _i('Jog, then A-skips, high knees and 3 build-up runs over 40 m', '8 min'),
        _i('30 m sprints, walk back slowly', '$sets x 6', '4 min between sets', week <= 4 ? 'About 90% effort' : 'Flat out'),
        _i('5-10-5 shuttle', '${week < lastWeek ? 5 : 3} reps', '60 s', 'Agility'),
        _i('Cool-down jog', '5 min'),
      ]);
    case 'easyWed':
    case 'easyFri':
    case 'easy':
      final time = week >= 8 ? '60 to 75 min' : (key == 'easyFri' ? '45 min' : '45 to 60 min');
      return Session(key == 'easyFri' ? 'Easy ride or a 45 min walk' : 'Easy ride', time,
          const ['Keep it truly easy. This is what lets you recover between sprints.'],
          [_i('Ride at a pace where you can chat', time)]);
    case 'tests':
      return const Session('Baseline tests', '40 min', ['Fill in what you can today. The rest can wait for another fresh day this week.'], []);
    case 'mobility':
      return Session('Mobility', '10 min', const [], _mobility);
    case 'mobilityLong':
      return Session('Long mobility', '25 min', const ['Do the routine twice, slowly, holding each stretch 30 s longer.'], [
        ..._mobility,
        _i('Seated forward fold', '2 min'),
        _i('Frog stretch', '2 min', '', 'Groin'),
      ]);
    default:
      return const Session('Rest', '', [], []);
  }
}

const tests = [
  ('Push-ups', 'Max in one set, chest to fist height'),
  ('Pull-ups', 'Max strict reps, or seconds of a slow negative'),
  ('Vertical jump (cm)', 'Standing reach mark vs. best jump mark, best of 3'),
  ('Broad jump (cm)', 'Two-foot take-off and landing, best of 3'),
  ('2.4 km run', 'Time on a flat route'),
  ('Easy loop heart rate', 'Average heart rate on the same easy ride each time'),
  ('Toe touch (cm)', 'Straight legs. Plus is past the floor, minus is short'),
  ('Deep squat hold (s)', 'Heels down'),
  ('Weight (kg)', 'Morning, after the toilet'),
  ('Waist (cm)', 'Tape at the navel, relaxed'),
];

const food = [
  ('Meals', 'Three real ones. Protein at each'),
  ('Around training', 'Something with carbs before and after hard sessions'),
  ('Fluids', 'Drink before you are thirsty, more when it is hot'),
  ('Sleep', 'Aim for 7 to 8 h, same bedtime'),
];
