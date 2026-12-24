# Plan your day

The daily view shows your whole day on one screen. You plan the day in it and you do your work in it.
This page tells you how to use the daily view.

## What the daily view shows

The daily view has three parts:

- Entries. These are the calendar events of the day.
- Tasks. These are the tasks that are due on the day or that you put on the day. They are in the
  order of their due time, the earliest first. A task with no time is a task for the whole day, and
  it is at the top. Tasks that are due at the same time go by title.
- The daily note. This is your note for the day in Trilium Next.

Tefteri does not store these items. They stay in your own apps. Tefteri changes them for you.

## Open the daily view

1. Log in to tefteri.
2. Choose Today in the menu, or press T.
3. To see a different day, choose the arrows or the date at the top.
4. Press Sync to get the newest data.

![The daily view for 2 November 2026. It shows two events, three tasks and the daily note.](../images/daily-view.png)

If you did not connect your apps, read [Connect your apps](connect-apps.md) first.

## Events that are over

An event is over when its end time is before the current time. The daily view shows an event that
is over in a lighter color, so that you see what is still to come.

![The daily view of a day that has passed. Both events are in a lighter color.](../images/daily-past-day.png)

When you open today, the list does not start at the top. It starts at the first event that is not
over, and the events that are over are above it. Scroll up to see them. If an event is on now, it
is not over, and the list starts with it. If every event is over, the list starts at the tasks. If
no event is over yet, the list starts at the top.

An all-day event of today is not over. The events that are over are always before it, so that
they are out of view and the list starts with the all-day event.

![The daily view at 10:00. The event Team standup is over and is scrolled out of view. The list starts with the event Dentist.](../images/daily-past-events.png)

The view keeps up with the time. An event gets the lighter color when it ends, and you do not need
to load the day again. The list scrolls once each time that you come to today, for example when you
choose Today. It does not move again while you read the day. A day that has passed shows every event
in the lighter color, and the list starts at the top. A day to come shows the events as usual.

## Add a task

1. In the daily view, choose the field Add a task.
2. Type the title of the task.
3. If you connected more than one task app, choose the app.
4. Press Enter, or choose the plus button next to the field.

![The Add a task field at the top of the daily view, with the text Book the train tickets.](../images/daily-quick-add.png)

The task goes to your task app, on the day that the view shows. If you want another project, use
the plus button at the bottom of the screen and choose Task.

## Complete a task

1. Find the task in the daily view.
2. Choose the circle at the left of the task. On a phone, the circle is large, so you can hit it
   with a finger.

The task app marks the task as done. The circle gets a check mark, and the title gets a line
through it. To reopen the task, choose the circle again.

## Edit a task

1. Choose the task. On a phone, touch the title.
2. Change the title, the due date, the time, the description or other fields.
3. Choose Save.

The daily view loads the day again. If you gave the task another due date, the task moves to that
day. Choose Cancel to close the window and keep the old values. If you changed something and
close the window another way, tefteri asks before it discards your changes.

A task with a time shows the hours of its block, for example `18:00 - 19:00`. The due time of the
task is the end of the block.

## Open an event

Choose an event to see and change its details.

## Delete a task

1. Find the task in the daily view.
2. Choose the bin at the right of the task.
3. Choose Delete to confirm.

The task is gone from your task app. You cannot undo this action in tefteri.

## Add to the daily note

The daily note keeps your short notes for the day. Tefteri adds your text to the end of the note. It does not change the text that is there.

A round button with a plus sign is at the bottom right of every screen. On a wide screen, it also says Add. Use it to add to the note from any place.

1. Choose the plus button. A menu opens with three choices: Daily note, Task and Calendar event.
2. Choose Daily note. You can also press D on any page, without the menu.
3. Type your text. You can type more than one line.
4. Choose Add to note. You can also press Ctrl+Enter.

![The Add menu on the daily view. It lists Daily note, Task and Calendar event.](../images/add-menu.png)

The Task choice opens the form for a new task. The Calendar event choice opens the form for a new event. The keys for these are N and Shift+N. Press A to open the menu from the keyboard.

You can write in Markdown, and the formatting stays in your note. Tefteri keeps your line breaks
too. These work:

| You type | You get |
| --- | --- |
| `**bold**` and `*italic*` | **bold** and *italic* |
| `# Title`, `## Part` | a heading |
| `- one` and `1. one` | a list |
| `> text` | a quote |
| `` `code` `` and a block between ` ``` ` lines | code, with its lines and spaces |
| `[words](https://example.com)` or a plain address | a link |
| `~~text~~` | text with a line through it |

Tables, with a header line and a line of dashes, work too. In Trilium Next, a text note keeps the formatting as formatted text. A Markdown note of Trilium
gets your text as you typed it. HTML that you type is not HTML: it shows as text, so a stray
`<` does no harm. The daily view also shows the note with its formatting.

The text goes to the note of today. In the daily view, it goes to the day that the view shows. To use another day, choose the date at the top of the sheet.

Press Esc to close the sheet. Your text stays.

![The sheet that adds a line to the daily note, with the date at the top and the button Add to note.](../images/daily-note-sheet.png)

Your text is there when you open the sheet again. If the note app does not answer, the sheet stays open and shows the reason. Your text is not lost.

If the day has no daily note yet, tefteri creates it in Trilium Next.

## If an app does not answer

If your task app or your note app does not answer, tefteri tells you. The change does not happen.
Tefteri does not keep the change to send it later. Fix the problem and make the change again.
Read [Troubleshooting](troubleshooting.md) for the steps.

If you and another app change the same item, read [Conflicts](conflicts.md).
