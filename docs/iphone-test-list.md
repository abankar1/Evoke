# iPhone test list

These are the things a Simulator can't prove. Alarms have never run at all yet, because the Simulator refuses AlarmKit, so start with section 1.

## Before you start

1. Delete any earlier build of this app from the iPhone. With a free Apple ID, the old copy can use up the slots the new one needs.
2. Connect the iPhone, open `Evoke.xcodeproj`, choose your iPhone at the top of the Xcode window, and press Run.
3. If iOS won't open the app, go to Settings > General > VPN & Device Management and trust your Apple ID.
4. Turn the ringer up. Alarms are meant to be loud.

The test buttons below are under Settings > Schedule, which only exists when you run from Xcode. A build from a free Apple ID stops opening after 7 days, and running it from Xcode again fixes that.

## 1. Alarms

| Try this | What should happen |
|---|---|
| Tap **Add a Test Alarm** and allow alarms. Turn on Silent mode and lock the phone. | It rings at the next full minute, with sound, on the Lock Screen. |
| When it rings, check the button says **Snooze 10 min**, then tap it. | The ring stops and nothing stays on the Lock Screen. Evoke shows the reminder as snoozed, and it rings again 10 minutes later. |
| When it rings, tap **Stop**. | The reminder moves to Done. |
| Add a test alarm and keep Evoke open. | When it rings, Evoke's pop-up opens as well as iOS's alarm. Saving a new time with **Done** in the pop-up silences the alarm, and **Stop** on iOS's alarm closes the pop-up. |
| Add a reminder with **Alarm** and **Nag Me** on. When it rings, tap **Stop**. | That ring ends, and the next nag still comes. |
| When a nag rings, tap **Done**. | The ring ends, no more nags come, and the reminder moves to Done. |
| Set an **Alarm** reminder to nag every 1 min for 2 hr. | The Nag Me screen says alarms can't nag more often than every 2 min, and that they stop after about 30 min unless you open the app. |
| Choose a sound for an alarm reminder. | The alarm plays that sound. |
| Quit the app by swiping it away, then let an alarm ring and tap **Done**. | It still finishes the reminder. |

## 2. Timers

| Try this | What should happen |
|---|---|
| Start a preset, then lock the phone. | The countdown shows on the Lock Screen and in the Dynamic Island. |
| Pause and resume it from the Lock Screen. | The ring moves later by the time spent paused. |
| Let it ring. | The alarm says how long the timer was, such as *Time's up · 5 min timer*. |
| Let it ring and tap **Repeat**. | It runs again from the start, and the app shows it running. |
| Make a queue with three 10-second steps. | One alert per step, in order, each saying what's next. |
| Pause a queue, then resume it. | The remaining steps move later by the time spent paused. |
| Tap **Stop** on a queue's last alarm. | The Lock Screen card goes away. |
| Tap **End Timer** on an earlier step. | The rest of the queue is cancelled. |
| Start a count-up timer and lock the phone. | It counts up on the Lock Screen, with Pause and Stop. |
| Tap a running timer, then turn the phone sideways. | Huge digits, and the screen stays on. |
| Tap the pencil after the Quick Timer buttons. Change one, add one and delete one. | The buttons under Quick Timer match. With 7, **+** is greyed out. |
| Start a timer set to **Notification** and leave the app. | When it ends, the card says **Time's up** and how long the timer was, with no buttons. It goes when you open the app or clear the notification. |
| Touch and hold that timer's notification and tap **Restart**. | The timer runs again from the start. |

## 3. Notifications

| Try this | What should happen |
|---|---|
| Tap **Add a Reminder That Nags**, lock the phone and let it nag three times. Touch and hold one on the Lock Screen. | The checklist appears above Done and the three snooze times. |
| Tick an item. | It ticks there, and the tick is in the app afterwards. |
| Tap **Done**. | Every notification from that reminder goes, and no more nags come. |
| Set a reminder to nag every 1 min for 2 hr and leave the app closed. | After about 56 min a notification asks you to open Evoke. Opening it lines up the next nags. |
| Add a reminder without choosing a sound and let it go off with the ringer on. | You hear Evoke's Classic Bell for about 4 seconds, not the iOS sound. |
| Add a reminder for more than a week away, close the app and leave it for a day. | Nothing goes wrong. iOS should let the app top up its schedule in the background. |

## 3b. Moving a reminder

| Try this | What should happen |
|---|---|
| Tap a reminder in **Due**. | The pop-up opens with a **Remind at** date and time set to now, −1 Hour, +1 Hour, −1 Day, +1 Day, **Done** and **Edit Reminder**. Both minus buttons are greyed out. |
| Tap **+1 Day**, then **+1 Hour**, then swipe the pop-up away. | The picker moves with each tap, and the minus buttons come alive. Swiping away changes nothing. |
| Do it again and tap **Done**. | The reminder shows as snoozed until that time. |
| Open a daily reminder that's still to come. | **+1 Day** is greyed out, since tomorrow already has one, and it isn't offered in the swipe or the menu. |
| Tap a reminder still to come, due at 17:00, at 14:00. | The same short pop-up opens, set to 17:00. −1 Hour makes it 16:00 and the button turns to **Save**, which saves it. **Done**, with the time left alone, marks it done. It then only goes off at 16:00, not at 17:00 as well. **Edit Reminder** opens the full editor. |
| In a one-off reminder's editor, tap +1 Day twice under **When**, then **Save**. Open the editor again. | The editor stays open while you tap, and **When** moves a day each time. After saving, the list shows the new time, and so does **When** when you open it again. **Cancel** instead leaves it where it was. |
| Tap a repeating reminder. | Its pop-up says **Moves only this time.** under the hour and day buttons, and its edit button reads **Edit Repeating Reminder**. |
| Tap **Edit Repeating Reminder** on a daily reminder that started days ago. | The editor is titled **Repeating Reminder** and says changes apply to every repeat from its next time. **When** shows that next time, not the day it started, and there's no **Move** section or hour and day buttons. |
| Mark a daily reminder done for today, then change its time in the editor and **Save**. | Today's stays under Done, nothing comes back as due, and tomorrow's and later ones are at the new time. |
| Move just today's repeat on its pop-up, then open the editor. | The note at the top says this time alone goes off at the moved time, and that a new time there replaces it. |
| Tick items on a repeating reminder's checklist, then mark it done. | The next repeat's checklist starts unticked, and the finished repeat's row under Done has no checklist count. A one-off, or a repeat's last time, keeps its ticks. |
| Tap a reminder under **Done**. | A card shows when it was done, with **Reopen** and **Edit Reminder** (or **Edit Repeating Reminder**) and no time to move. **Reopen** closes the card and the row lifts back out of Done. |
| Tap a reminder's circle to mark it done. | A firm tap. The circle fills and a tick is drawn in, a line strikes through the title, then the row slides off to the right and the rows below close up. It shows up under Done struck through, or at its next time, open, if it repeats. With Reduce Motion on, it just moves. |
| Tap a reminder's circle twice quickly. | It's marked done once. A repeating reminder's next time stays open. |
| Settings > **Marking Done**: choose **Fall Away**, then tap the sample row. Mark a reminder done in the list. Choose **Strike Off** again afterwards. | The sample plays each animation as soon as it's chosen, and again on a tap. With Fall Away, the row ticks, tips back and fades away, and isn't struck through under Done. |
| Tap **Done** in a reminder's pop-up without changing the time. | The pop-up slides away, then the row is ticked and struck off the same way. |
| In the editor, tap the time chip next to **When**, then the date chip, tapping each twice. | The chips themselves never move. The time wheels or the calendar open and close underneath, and only the rows below slide to make room. Every tap counts, including the first one after the editor opens. |
| Tap a reminder under Done, tap **Edit Reminder**, wait a minute or two, then tap **Save** without changing anything. | Its time in the list is the same as before. |
| Mark a reminder done with several below it, then reopen one under Done. | The rows around it slide smoothly into their new places, with no jump. |
| With **All** showing, tap the tick on a reminder under Done. | A light tap. The tick and the line through the title draw back, and the row lifts up and fades, then the reminder goes back to its place, rising into it if that part of the list is on screen. |
| Tap **Quick reminder**, type something, then swipe down anywhere. Again, and tap anywhere outside the panel, the header included. | The field grows into one glass panel with the times inside it. Either way it closes without adding a reminder, and nothing behind it scrolls or opens. The time buttons still add one. |
| With 30 or more reminders, tap **Quick reminder** and put it away a few times, then flip **Show Quick Reminder Toolbar** in Settings a few times. | The toolbar and the switch move the moment they're touched, with no pause before the animation. |
| Open a reminder's pop-up. | The row reads **Remind at**, then the time, then the date (Today, Tomorrow or the date), both chips the same size. |
| Settings > **Quick Reminder Toolbar**: turn **Show Quick Reminder Toolbar** off, then on. **Reset Settings**. | The switch and note change at once, then This evening and Tomorrow slide away in their own section, with nothing overlapping; the Reminders screen changes after that and takes the field and its tip off the Reminders screen; on brings them back. Reset asks first, then puts every setting, the filter and the quick timers back; reminders, timers and backups stay. |
| In the pop-up, tap +1 Hour and +1 Day a few times, then **Done**. Open the calendar on the date and pick a few days. | A small tap for each button, a firm one for **Done**, and a light tick for each day picked, like the time wheels give. |
| Swipe a reminder left. | **+1 Hour** and **+1 Day** sit next to Delete. |
| Touch and hold a reminder. | **1 Hour Later** and **1 Day Later** are at the top of the menu. |
| Tap a reminder's circle or swipe it right. | A buzz as it's marked done, and a lighter one when it's reopened. |
| Touch and hold a reminder's notification. | **Snooze 1 day** is under the other snooze times. |

## 4. Places

| Try this | What should happen |
|---|---|
| Make a reminder for somewhere you can walk to, set to **Arriving**. Leave, then come back. | A notification when you arrive, even with the app closed. Touch and hold it and only **Done** is offered. |
| Set one to **Leaving**. | A notification as you leave. |
| Turn on **Every Time**, then tap **Done** on the notification. | It alerts again the next time. |

## 5. Everything else

| Try this | What should happen |
|---|---|
| Say "Add a reminder in Evoke", and "Start a timer in Evoke". | Siri asks what it needs and does it. |
| Open the Shortcuts app and search for Evoke. | Four actions are there. |
| Settings > Import from Reminders. | Your reminders are listed, and the ones you import keep their dates and repeats. Apple's app is unchanged. |
| Touch and hold a reminder, and open one in the editor. | There's no Share anywhere: not in the menu, and not in the editor's toolbar. |
| Settings > Backups > Back Up Now, delete a reminder, then restore. | The reminder comes back. |
| Settings > Backups > Back Up Now. | **Back Up Every Day** is first on the screen. The icon shrinks and a ring turns around it for a moment, then the new backup appears at the top of the list under Restore. There is no **Also Save To**. |
| Add the Up Next widget to the Home Screen and the Lock Screen. | It shows what's coming and how many are due. |
| If you have an Apple Watch, let a reminder go off. | The notification and its buttons appear on the Watch. |
| Turn on VoiceOver and go through the main screens. | Everything is read out sensibly and can be used. |
| Turn on Dark Mode and tap **Quick reminder** with a few reminders in the list. | The panel above the keyboard is dark too, and nothing shows through the time buttons. |
| Look at the top left of Reminders. | An orange filter that says **All**. Choosing Upcoming or Done changes the list and the button's words, and the choice stays after closing the app until **Reset**. |
| Scroll the Reminders, Timers and Settings lists. | They slide under a glass band at the top and bottom, the same on every tab. |

## 6. AlarmKit Lab

Settings > AlarmKit Lab runs the experiments in [alarmkit-lab.md](alarmkit-lab.md), which measure how AlarmKit really behaves. **Long title** matters most, followed by **Ignored alarm**, **Custom sound, 28 s**, and **Alarm limit**. When you're done, connect the iPhone and I can read the results from it, or use Share Log.
