// Steps for the example tasks: (what to do, where to start).
// Every first step takes about two minutes and needs no decision.
const seedSteps = <String, List<(String, String)>>{
  'Write the monthly report': [
    ('Open last month\'s report', 'Save a copy with the new month in its name. That is all for this step.'),
    ('Update the numbers', 'Only the table. Ignore the text.'),
    ('Write three sentences', 'What went well, what did not, what comes next.'),
    ('Read it aloud once', 'Fix only what makes you stumble.'),
    ('Send it', 'Finished is better than perfect.'),
  ],
  'Answer the three oldest emails': [
    ('Sort your inbox by oldest', 'Star three. Answer nothing yet.'),
    ('Answer the easiest one', 'Two sentences are enough.'),
    ('Answer the other two', 'If you need more time, write exactly that, with a date.'),
  ],
  'Prepare the team presentation': [
    ('Write one sentence', 'What should people remember afterwards?'),
    ('Write five slide titles', 'Titles only, on paper.'),
    ('Fill one slide', 'The one you already know best.'),
    ('Fill the rest', 'One picture or three lines per slide.'),
    ('Say it once, standing up', 'Time it. Cut whatever feels long.'),
  ],
  'Tidy the shared folder': [
    ('Open it and look', 'Change nothing. Count the loose files.'),
    ('Make one folder called Archive', 'Move everything older than a year into it.'),
    ('Name the five most used files properly', 'Date first, then the subject.'),
    ('Tell the team', 'One line: what moved, and where.'),
  ],
  'Plan next week': [
    ('Open your calendar', 'Look only at what is already fixed.'),
    ('Pick three things', 'If only these get done, the week was good.'),
    ('Give each one a day', 'Leave one afternoon empty on purpose.'),
  ],
  'Clear one shelf': [
    ('Choose the smallest shelf', 'Take a photo of it.'),
    ('Take everything off', 'Wipe it.'),
    ('Put back only what belongs', 'The rest goes into one box.'),
    ('Deal with the box', 'Bin, give away, or the right room.'),
  ],
  'Book the dentist': [
    ('Find the number', 'Write it down next to your calendar.'),
    ('Call, or use the website', '"I would like a check-up. What is your next free morning?"'),
    ('Put it in your calendar', 'With an alarm the day before.'),
  ],
  'Back up your photos': [
    ('Find a cable or a drive', 'Put it next to your phone.'),
    ('Copy this year\'s photos', 'Only this year. Start it and walk away.'),
    ('Open three of them on the drive', 'A backup counts once you have seen it work.'),
  ],
  'Call someone you miss': [
    ('Think of one person', 'The first name that came up.'),
    ('Send one line', '"Thought of you. Do you have ten minutes this week?"'),
    ('Call', 'You do not need a reason.'),
  ],
  'Fix the thing that squeaks': [
    ('Find out where it squeaks', 'Move it slowly and listen.'),
    ('Get the oil or the screwdriver', 'Put it next to the thing.'),
    ('Try once', 'Better is good enough.'),
  ],
};

const seedTopicSteps = <String, List<(String, String)>>{
  'Accounting basics': [
    ('Start the first double-entry problem', 'Write the two accounts on paper. Nothing else yet.'),
    ('Solve ten double-entry problems', 'Mark each debit and credit. Both sides must match.'),
    ('Read one company report', 'Circle profit, cash and debt.'),
    ('Explain the company on one page', 'Use those three numbers, in your own words.'),
  ],
  'Python': [
    ('Make a folder with five test files', 'Empty ones are fine.'),
    ('Write a script that renames them', 'Start by only printing their names.'),
    ('Write down one boring thing you repeat', 'Something you do every week.'),
    ('Make a small tool for it', 'Use it for a week, then fix what annoys you.'),
  ],
  'Cooking': [
    ('Pick one dish', 'Something you have eaten and liked.'),
    ('Cook it with a recipe', 'Write down what you would change.'),
    ('Cook it again without looking', 'Guess. It is dinner, not an exam.'),
    ('Do the same with four more', 'One a week is plenty.'),
  ],
  'Spanish': [
    ('Look at your desk', 'Write down ten things you see.'),
    ('Learn their names', 'Stick a note on each one.'),
    ('Say five sentences about your day', 'Aloud, and badly.'),
    ('Talk to someone for five minutes', 'Tell them first that you are learning.'),
  ],
  'Photography': [
    ('Put one object by a window', 'A cup will do.'),
    ('Take ten pictures of it', 'Move yourself, not the cup.'),
    ('Choose a theme', 'Hands, doors, shadows, anything.'),
    ('Finish a series of eight', 'Throw away the rest.'),
  ],
  'Reading': [
    ('Put the book on your pillow', 'You have to move it before you sleep.'),
    ('Read one chapter', 'Write one sentence about it.'),
    ('Finish the book', 'Or stop it on purpose. That counts too.'),
    ('Do it twice more', 'Choose thin ones.'),
  ],
};
