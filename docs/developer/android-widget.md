# The Android home screen widget

The widget is native Android code in `frontend/android/app/src/main`. It has four buttons that
open a view of the app. Flutter does not draw it, because a widget runs outside the app.

## Parts

- `NavWidgetProvider.kt` is the `AppWidgetProvider`. It gives each button a `PendingIntent` that
  starts `MainActivity` with a link such as `tefteri://app/week`.
- `res/layout/tefteri_widget.xml` is the layout: four equal buttons with an icon and a label.
  It uses only views that a `RemoteViews` can show.
- `res/xml/tefteri_widget_info.xml` sets the size: 4 cells wide and 1 cell high
  (`targetCellWidth`, `targetCellHeight`, and a minimum of 250 dp by 40 dp for older launchers).
- `AndroidManifest.xml` declares the receiver and a `VIEW` filter for `tefteri://app`.
- The colors are those of `lib/theme/palette.dart`, with a dark version in `values-night`.

## How a button opens a view

Flutter gives the path of the link to the router. When the app starts from the link, the path
is the initial route. When the app is open, `MainActivity.onNewIntent` sends it as route
information. The intent flags `NEW_TASK`, `CLEAR_TOP` and `SINGLE_TOP` keep one instance of the
app. `go_router` then opens the view. No Dart code is special for the widget.

| Button | Link path | View |
| --- | --- | --- |
| Today | `/daily` | the plan of the day |
| Week | `/week` | the week |
| Month | `/month` | the month |
| Planner | `/` | the planner |

The Month button opens the monthly theme plan and review. The route stays `/month`.

The paths are the ones of `lib/core/shortcuts/keymap.dart`. To change a button, change the
`buttons` list in `NavWidgetProvider.kt`, and the layout, the icon and the strings.

## The agenda widget: links, cache and retry

A tap on a row of the agenda opens a link on the planner route with the day and the item:
`tefteri://app/?date=2026-11-22&task=<id>` or `&event=<id>` (`rowLink` in
`AgendaWidgetService.kt`). The plus button opens `...&add=menu`. The planner (`PlannerScreen`)
reads `task`, `event` and `add`, opens the details pop-up or the Add menu, and then takes those
parts out of the address. Without that step, a second tap on the same row would be the same
address and would not open anything. The links of the reminder notifications use the same
parameters.

The list never waits for the network. Android runs `onDataSetChanged` under a lock that the
list shares with drawing, so a slow request there froze every tap of an arrow or a tab.
`AgendaWidgetService` now reads only the answer that the phone kept (`AgendaData.keptRows`) and
draws it at once. Then it calls `AgendaRefresher.request` for the shown day.

`AgendaRefresher` asks the server on three background threads. It does these things:

- It skips a day that was loaded in the last 60 seconds, and a day that is already being asked
  for.
- It loads the day before and the day after as well, so the next arrow finds its day ready.
- It leaves a day that failed alone for 15 seconds, so a tap does not start a new round of asks.
- When an answer changes the list, it tells the widgets that show that day to read the list again.
- The refresh button asks with `force`, even when the day is fresh.

`AgendaData.refresh` asks the server up to `ATTEMPTS` times with `retryDelayMillis` between the
asks. An answer that can be read is kept in the `tefteri_agenda_cache` preferences, by day, for
14 days. When every ask fails and a kept answer exists, the factory shows a first row with the
text `agenda_stale`. A day that was never loaded shows `agenda_loading`, and then
`agenda_failed` if the asks failed. A 401 answer, or no login, clears the cache.

The launcher may apply the full update of the widget late, or drop it. So `pushHeader` sends the
date and the tabs again as a partial update: after each tap, 300 ms and 1.5 s later, and each time
the list is told to change. Each send reads the stored state when it runs, so it never brings back
an old date.

The tabs only change what is shown of the kept answer, so a switch makes no request. The header
and the list read the same stored view, so they agree.

The tests in `AgendaWidgetTest.kt` use a slow local server and real threads to check that the
list answers in well under the delay of the server.

## Tests

`frontend/test/core/home_screen_widget_test.dart` starts the app from each link and sends each
link to the open app. It also checks that the Kotlin file, the layout, the size and the manifest
agree with the routes of the app.

The widget itself is not tested in CI. No build job runs it on a device or an emulator. To try
it, build the APK, install it, and add the widget as the user guide says.

## The buttons of a task notification

`ReminderScheduler.show` adds three actions to the notification of a task (`kind` task with a
`task_id` that `GET /reminders` sends): `TaskOp.COMPLETE`, `NO_DATE` and `TOMORROW`. Android shows
three actions at most. Each action is a broadcast to `ReminderReceiver` (`ACTION_TASK`) that holds
the whole reminder (`putItem`) and the operation. The receiver calls `TaskActions.run` on another
thread, with the login that the app saved:

| Operation | Call |
| --- | --- |
| complete | `POST /tasks/{id}/complete` |
| no date | `DELETE /tasks/{id}/schedule` |
| tomorrow | `POST /tasks/{id}/tomorrow` |

When the call works, the notification is cancelled and the alarms are set again (a task that
moved has a new reminder time). When it fails, `show` posts the notification again with a line
that says why. A 404 counts as done only when the body has the code `not_found` or `remote_gone`
(the task is gone). A plain 404 is a server that does not have the route, and counts as a failure.

`POST /tasks/{id}/tomorrow` is in `TaskService.move_to_tomorrow`. It uses the time zone of the
user, keeps the hour and the minute (also across a change of summer time), keeps a whole-day task
whole-day, and answers 422 `no_due_date` for a task with no due date.

## The two views and the header

The widget has two views of one day, events and tasks, with a tab for each at the top
(`agenda_tab_events`, `agenda_tab_tasks`). The tab sets the preference `view_<widget id>` (`events`
by default) and redraws the widget. The factory reads the same answer for the day and keeps the
rows of the chosen view (`AgendaItem.isTask`). The scroll to the next event is only for the events
view of today, and a tab change forgets that the day was scrolled, so that the list scrolls again.

The header is one function, `AgendaWidgetProvider.applyHeader`: the text of the date and the look
of the two tabs (`setBackgroundResource` and `setTextColor`). A full redraw calls it, and so does
the partial update of the list scroll (`AgendaScroll.scrollTo`).

Do not update the widget in parts after the data loads (for example to show a status line). The
date went back to "Today" on a day that was not today, a moment after the list loaded, when the
note about an old list was an update in parts. A note about an old list is now a row of the list.
