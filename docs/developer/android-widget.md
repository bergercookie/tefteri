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

## The agenda widget

The agenda widget follows the usual design of an Android widget with a list:

1. The phone keeps the data.
2. The widget is drawn from that data only.
3. A job brings the data up to date.

| File | Task |
| --- | --- |
| `AgendaWidgetProvider.kt` | receives the taps and the updates |
| `AgendaState.kt` | keeps the day, the view and the earlier events of each widget |
| `AgendaRender.kt` | draws a widget from the state and the kept answers |
| `AgendaSync.kt` | the job that asks the server |
| `AgendaData.kt` | the request, the kept answers and the login |

### A tap

Each tap does three things. It writes the new state to disk, it draws the widget and it asks for
a run of the job. Nothing waits for the network. The taps are foreground broadcasts, so that they
do not wait in the queue of the background broadcasts.

A widget is always drawn whole, with one `updateAppWidget` call. The header, the notes and the
rows go together, so the date and the list cannot disagree. The rows are part of the update
(`RemoteViewsCompat.setRemoteAdapter` from `androidx.core:core-remoteviews`). Android 12L and
newer take them directly. On older versions, the service of that library keeps them on disk and
gives them to the list. The app has no list service of its own.

Do not add partial updates or delayed updates of the widget. A full draw from the state is cheap,
and it is always correct.

### Network

Only `AgendaSyncService`, a `JobService`, makes requests for the widget. Do not start a request
from the provider or from a thread of your own. After the phone removes the app from memory, such
a process is in the cached state. Android can freeze it, and Android 15 refuses its network
requests. The widget then said "Offline" until the person opened the app.

The job needs a network. It is expedited on Android 12 and newer, because the person waits for
it. There is one job. If a tap comes while the job runs, the job reads the state again before it
ends. When a day on a widget cannot be reached, the job asks JobScheduler for another run, later
each time.

The job loads the days on the widgets first, then the day before and the day after each, so the
next arrow finds its day ready. An answer that is younger than 60 seconds is current. The refresh
button, and leaving the app (`MainActivity.onStop`), make all kept answers old.

### The kept answers and the login

An answer that can be read is kept in the `tefteri_agenda_cache` preferences, by day, for 14
days. The cache also keeps the fact that the last request for a day failed, and which login the
answers belong to. A change of the login or a sign-out clears it. After a 401 answer, the widget
does not send that token again, and it asks the person to sign in.

### When the widget changes with no tap

`AgendaRender` sets an alarm for the next end of an event of today, or for the next day. The
alarm does not wake the phone. `updatePeriodMillis` also updates the widget every 30 minutes.

### Links

A tap on a row opens a link on the planner route with the day and the item:
`tefteri://app/?date=2026-11-22&task=<id>` or `&event=<id>` (`rowLink` in `AgendaRender.kt`). The
plus button opens `...&add=menu`. The planner (`PlannerScreen`) reads `task`, `event` and `add`,
opens the details pop-up or the Add menu, and then takes those parts out of the address. Without
that step, a second tap on the same row would be the same address and would not open anything.
The links of the reminder notifications use the same parameters.

The app permits plain `http` (`usesCleartextTraffic`), because a server on a home network can use
it, and the Dart client of the app already does.

## Tests

`frontend/test/core/home_screen_widget_test.dart` starts the app from each link and sends each
link to the open app. It also checks that the Kotlin files, the layout, the size and the manifest
agree with the app.

`just frontend::test-android` runs the Kotlin tests in `frontend/android/app/src/test` on the JVM
with Robolectric. It needs the Android SDK. CI runs it in the `android-tests` job. No job runs
the widget on a device or an emulator. To try it, build the APK, install it, and add the widget
as the user guide says.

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
