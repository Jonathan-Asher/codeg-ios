# Changelog

All notable changes to Codeg for iOS are recorded here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Add changes under `## [Unreleased]` as you land them. When you cut a release,
`scripts/release.sh` moves that section under a new version heading and reuses
the text as the git tag message and the GitHub Release notes.

## [Unreleased]

### Fixed

- A session forked on the phone now lands in the same space as the original
  (2027-01-01). It used to be in no space at all until you moved it there.
  "Fork from here" keeps the original in the space too. A session that is in
  several spaces gets its fork in the one on screen. A session in no space
  leaves its fork in none, as before.

### Added

- "Rename…" in the long-press menu of a session, in every list of the selected
  server: the space pages, folders, Activity and Search (2027-01-02). Until now
  a session could only be renamed from its own ⋯ menu.

- The "Waiting for you" widget shows the state of your work while nothing
  waits (2026-12-31): how much is moving, stalled and went live today, with the
  last seven days as bars on the medium size and the work by subject on the
  large one. The numbers come from a program you name on your codeg server
  (from fork.298 on); without one the widget says "Nothing needs you" as
  before. A question always comes first.

- A large size of the "Waiting for you" widget (2026-12-31). It has room for
  questions with three answers, which the medium size can only open in the
  app, and for a longer question. The answers stand under each other, each
  with a line on what it does when your codeg server sends one (from
  fork.296 on). As before, an answer takes two taps. To add it: hold the Home
  Screen, Edit, Add Widget, Codeg Plus, and swipe to the second size.

- A Home Screen widget, "Waiting for you" (2026-12-30). It shows the question
  that has waited longest on the selected server, with its two answers; the
  recommended one is white. The first tap shows your answer in full, and
  "Send answer" sends it, so nothing goes out on a single tap; sending needs
  an unlocked phone. The arrow goes to the next question. Questions with more
  options, several choices or a typed answer, permission requests and plans
  have an Open button to the session. When nothing waits it says "Nothing
  needs you". It also says when the server can't be reached, when you are
  signed out, how old the list is, and when a question was handled elsewhere
  before your answer. A new question's notification refreshes it, also with
  the app closed. To add it: open the app once after the update, then hold the
  Home Screen, Edit, Add Widget, Codeg Plus.

- Copy one part of a reply (2026-12-28). A long press on a reply now lifts
  only the part under your finger (a paragraph, a heading, a quote, a table,
  a code block or one list item), and Copy copies that part, ready to paste:
  a quote without its `>` marks, code without its fences, a list item
  without its bullet or number, a heading without its `#`. Copy List copies
  the list the item is in, Copy Section everything under the same heading,
  bold title or numbered item, or between two dividing lines, and Copy Whole
  Message the whole text, as Copy did before. So in a reply with five drafts
  for five people, each can be copied on its own. An entry that would copy
  the same as another isn't shown. Select Text is as before, for the whole
  text, now also from a code block in a reply. Plans, reasoning, sub-agent
  results and tool output shown as text have the same menu.

- Google Antigravity and Mistral Vibe as agents (2026-12-19). Both now show
  with their own name and mark everywhere an agent appears (Antigravity's
  arch, Vibe's pixel M) instead of as an unknown agent. Settings › Agents ›
  Google Antigravity has the desktop panel's settings: the authentication
  method (Sign in with Google, Gemini Enterprise, Gemini API key or Gemini
  Enterprise Agent Platform) with the key, project or location it needs and a
  warning when one is missing, the permission mode (follow the session's mode,
  or Turbo, which approves every tool request), the terminal sandbox and
  telemetry. When Antigravity is bound to a model provider, the provider and
  its format show read-only and the binding is kept as it is; picking a
  provider, the browser-free sign-in and signing out stay on the desktop.
  Settings › Agents › Mistral Vibe shows the installed and minimum versions
  and whether Vibe is signed in to Mistral, with how to sign in, install and
  upgrade on the machine codeg runs on; nothing is changed from the phone.

- Mistral Vibe on Usage & Subscriptions (2026-12-19). Beside the Mistral
  card, a Mistral Vibe card shows how much of this month's Vibe allowance is
  used, when it resets, the plan and whether pay-as-you-go is on, with a
  warning from 80% and when it is used up, as the desktop's card does. When
  Vibe reports no numbers it says why (not signed in, signed in with an API
  key, a Team plan, or Vibe's own reason).

- Usage & Subscriptions (2026-12-16). Settings › Usage & Subscriptions
  shows, for each codeg server, what the desktop's Subscription usage page
  shows. The Claude account pool lists every account with its 5-hour and
  weekly bars, what is used and left, when each resets, whether it is
  serving, exhausted, paused or held by its reserve, and how much of its use
  came from elsewhere. From the phone you can reorder the accounts (or drag
  them in Reorder Accounts), go back to automatic routing, make one
  preferred, pause or resume one, set its reserve, recheck it, use one of its
  resets, sign it in again, rename or remove it, add an account (the sign-in
  page opens in Safari and you paste back the address it ends on), and
  restart the pool when a change waits for it. Codex shows its weekly limit
  and its usage-limit resets with Use Reset; Grok its pay-as-you-go and
  prepaid credits; Google Antigravity its quota, or that its CLI isn't
  installed; Mistral the billing month's spend through Pi, with its plan
  settings; and other agents their token counts. A change the server refuses
  shows the server's reason.

- Choose a model by its provider (1.4.17, 2026-12-12). When a session's
  model list spans two or more providers and nine or more models, as Pi's
  usually does, the options sheet shows it as one row with the current
  model and its provider ("GLM 5.3 · Mistral"). Tap it for the providers,
  each with its number of models and the current model's provider checked,
  then tap a provider for its models; picking one applies it and returns to
  the sheet. The search field above the providers matches provider and
  model names and lists the matching models under their providers, so
  "glm mistral" finds Mistral's GLM 5.3 in one step. Providers are spelled
  as on the desktop (BaseTen, FriendliAI, Z.ai). Shorter lists keep their
  rows in the sheet, as before.

- Spaces on the iPhone (1.4.17, 2026-12-13), the same named, colored tab
  sets as codeg's desktop, kept in step both ways. The Chats tab now shows
  one space at a time: swipe left or right to go to the next one, the page
  following your finger and its color blending into the next space's. Every
  saved server's spaces sit side by side in one row, each labelled with its
  server. A space lists the sessions open as tabs in it, in the desktop's
  tab order with pinned tabs first, with their live status. The Default
  space also lists every session open in no space, grouped by folder as
  before. Tap the space's name for the list of all spaces, with what's
  working and what waits for you in each: add a space (name, emoji, one of
  the desktop's colors or your own, and how strongly it tints), rename,
  recolor, reorder or delete one, and manage servers. The dots under the
  name go straight to a space, and a dot carries a mark when a session
  there waits for you. Long-press a session to move it to another space,
  add it to one, or remove it from its space (which closes its tab on the
  computer too). A task started from a space joins it. Opening a session
  on the phone doesn't change the desktop's tabs. The spaces show at once
  from the last copy, also offline, and a server whose codeg has no spaces
  shows its sessions as one list as before. On iPad the sidebar lists the
  spaces.
- Archive a single session (1.4.17, 2026-12-13). Long-press a session, or
  open its ⋯ menu, and choose Archive Session: it leaves the lists for a
  folded "Archived" row at the bottom (on the Default space and in a
  folder's full list), its tabs close in every space and its pin is
  removed, as on the desktop. Search and links still open it, marked
  Archived, and Unarchive Session brings it back. A session that is still
  running keeps running, and still tells you when it needs you. Offered
  once your codeg server can archive a single session.

- Speech mode: hear a session's replies as they arrive (1.4.17, 2026-12-13).
  A speaker button in each session's navigation bar, beside Talk, turns it
  on for that session; it is off by default and remembered for the session
  on this iPhone. While it is on, every new reply in the session on screen
  is read aloud while it streams, a sentence at a time, with read aloud's
  voice (the on-device Hebrew and English voice once downloaded, the
  iPhone's own voice until then). Code blocks, diffs, lists of files, tool
  calls and their output, sub-agents and Markdown symbols are left out, and
  a reply that goes on after a tool call goes on in the same queue. The
  history the session opens with, and replies that finished before it was
  switched on, are not read. With the screen locked or the app in the
  background it keeps reading while a reply is on its way, and lets the
  app sleep once the reply ended and was read. The Lock Screen shows the
  session with pause, play, next sentence, the sentence again and stop;
  calls and other apps' audio pause it and it goes on when they end;
  headphones taken out pause it. The speech stops at once when you switch
  it off, leave the session, send a message (its reply is read), stop the
  turn, or start Talk, dictation, read aloud or a clip. If the voice or the
  audio fails, a one-line notice says so once and the session carries on.

- Replies ready when you come back (1.4.17, 2026-12-13). Send a message,
  leave the app, come back a few minutes later: the reply that finished
  meanwhile is already on screen, with the turn shown as finished, instead
  of loading once you're back. When a turn ends, your codeg server wakes
  the app in the background with the turn's notification, or with a silent
  push when it sends you no alert (turn alerts off, or "Only when away"
  while you're at your desk), and the app reads only what changed. A reply
  still streaming when you leave keeps coming in for the app's first half
  minute in the background. iOS decides when an app may run in the
  background: in Low Power Mode, with Background App Refresh off, or after
  you swipe the app away, the reply loads when you come back, but now
  without the reconnect and the waits before it. Measured against a mock
  server whose every answer waits 50 ms: 1.8 s before, on screen at once
  with the push, 0.09 s without it (at 250 ms: 2.9 s, at once, 0.3 s).
  Settings › Notifications › Load replies in the background turns it off.
  Needs a codeg server that sends the reply prefetch; with an older one the
  app works as before.
- Search every server at once (1.4.16, 2026-12-10). With two or more codeg servers saved, the
  Search tab looks for sessions and messages on all of them, and each
  result says which server it is on. Results are sorted by how recent or
  how good a match they are, not by server. A server that answers quickly
  shows its results at once; one that doesn't answer within a few seconds
  (a Mac asleep, say) gets a quiet "not reachable" line with Try Again
  while the others' results stay. Tapping a result opens it on its own
  server, switching to that server as a codeg link does, and Back returns
  to the same results. A switch above the results picks All Servers or just
  the current server; All Servers is the default and the choice is
  remembered.
- Set API keys on your codeg servers from the iPhone (1.4.14, 2026-12-05).
  Settings › API Keys lists your saved servers, and each one's screen,
  headed with the server's name, shows the dictation clean-up and
  translation providers (Groq, Cerebras and the others codeg offers, and a
  custom endpoint) and the model providers, each with only Key set or Not
  set. Tap one to type or paste a key, masked with show and hide; it goes to
  that server only and is never kept on the iPhone. A dictation provider's
  key can be removed (after a confirmation), and the provider used for
  clean-up can be switched there. Agent keys stay in Settings › Agents,
  linked from the same screen. The same commands as codeg's desktop
  Settings.
- Edit your messages in Pi sessions too (1.4.14, 2026-12-05), as on the
  desktop: long-press a message you sent, Edit Message. It is offered once
  the Pi adapter says it forks exactly at a reply (pi-acp 0.0.34-steering.3
  and later), which the iPhone then remembers for that server. An edit whose
  text is a `/btw` side question can't be saved, as on the desktop.
- Drafts that follow you between devices (1.4.13, 2026-11-29). What you type
  in a session's message bar is kept on its codeg server and shows in the
  same session on the Mac (a local or remote window) and in a browser, and
  what you type there shows here, live while the bar here is empty or
  unchanged. If you have edits here the server hasn't seen, nothing is
  overwritten: a banner says "Draft changed on <device>" with Use It and
  Keep Mine. Sending a message, queueing one while the agent works, putting
  it into the running turn or asking `/btw` clears the draft everywhere.
  Text only: attachments stay on the iPhone, and a new session's draft is
  shared from its first message on. Settings › General › Drafts turns it off
  for this iPhone. Needs a codeg server with draft sync.
- History pictures as previews, and codeg's session links (1.4.12,
  2026-11-20). With a codeg server that has them, a session's screenshots
  and other large pictures come as small previews: opening a session reads
  a few KB where it read megabytes, and the copy saved on the iPhone stays
  small. Tap a preview for the full picture, fetched once and kept on the
  iPhone. Copies saved before are made small the next time they open. An
  edited message still sends its pictures whole. Session Details shows what
  the last load cost, and on such a server how much of the time was the
  server's. `codeg://session/<id>?server=<server>` links, which agents write
  into notes and the Mac app opens, now open on the iPhone too: on the saved
  server they name (by the server's id, the name it is saved under, or its
  address), switching to it. A link to a server that isn't saved, or to a
  session that isn't there, says so.
- Side questions with `/btw` (1.4.11, 2026-11-18). Type `/btw` and a
  question in a session's message bar to ask the agent something about the
  session without adding to it: the answer comes from what the session
  already knows, without tools, while the agent works or between turns. A
  side question is never sent as a message, never waits in the queue, never
  goes into the running turn and never shows in the conversation. On iPad
  the answer shows as Markdown in a panel above the message bar; on iPhone
  in a sheet. While it is on its way there is Cancel, and an answer has Copy.
  `/btw` alone opens the earlier answers of the session, one step at a time.
  A question that failed, say it got no answer in time, says why and has Try
  Again. `/btwx` and a `/btw` after other text are ordinary messages. Works
  with sessions whose agent answers side questions on the codeg server:
  codeg's Claude Code today, and Pi from the next codeg release. Elsewhere
  (other agents, an older server) the text stays in the message bar and a
  note says the agent can't answer `/btw` side questions.
- Activity for every server (1.4.10). With two or more servers saved, the
  Activity title is a menu, as the Chats one is: All Servers, then each
  server with a checkmark on the one shown, then Manage Servers…. Picking a
  server selects it for the whole app, as from Chats. All Servers shows one
  feed of every server's sessions, Running, Last 24 Hours and Earlier, most
  recent first as before, with the server's name under each session. A tap
  on a session of another server switches to that server and opens it; Back
  returns to the feed, still on All Servers. When a server can't be reached,
  say a laptop asleep on battery, the other servers' sessions still show,
  its own stay as it last sent them, and a small note says "Couldn’t reach
  MacBook Pro" with the time they are from; it can be dismissed until that
  server answers and fails again. A single missed refresh stays silent.
  While All Servers is chosen, the Activity tab's badge counts the running
  sessions of every server. The choice is remembered; with two or more
  servers and no choice made yet, Activity starts on All Servers. With one
  server Activity looks as before. On iPad the Activity section of the split
  view has the same menu and feed. The other servers are checked every 25
  seconds, as the selected one is, only while All Servers is chosen and the
  app is in front; the selected server's own check, which feeds the Folders
  counts, Waiting for you and the rest, is unchanged. A session of another
  server offers Open and Copy Title on a long press, since Fork, Pin, Move
  and the rest act on the selected server. The No Server Selected screen now
  points to the menu at the top instead of the Chats tab. Works with any
  codeg server; nothing new is needed on it.
- Pi's sub-agents, background jobs and the runs Pi starts by itself (1.4.9).
  A Pi `subagent` call is one card: the agent (with how many sub-agents a
  workflow ran), Running, Completed, Failed, Paused or Stopped and how long it
  took, then a row per sub-agent (a workflow lane, a parallel task or a chain
  step) with its status, the tool it is running while it works, its turns and
  tokens, the first line of its result or error, and the questions it asked
  with Pi's answers; then the run's own error (the rest under More), its
  result under Result, and What the model saw, the notices Pi was given,
  verbatim. A row with a session opens that sub-agent's own session,
  read-only, as a Pi transcript, with Refresh while it still works. A
  `bgj_run` command says how its background job is going instead of a check
  mark: Running, then Exit 0 · 25s, Failed · exit 1, Killed (bgj_kill) or
  Ended, or No exit recorded when the transcript never saw the end, with the
  job's last output; a run of `bgj_status`, `bgj_wait` and `bgj_kill` calls is
  one card with a row per job, its latest state, how many times it was
  checked and its output. The cards keep up after the turn that launched
  them: the server's newest card for a call (its `tool_card` events, and the
  snapshot's `tool_cards` when the session opens) is drawn wherever the call
  is, live or in history, until the transcript has the run's end, and the
  session keeps listening while a run or job goes on, and for a little while
  after the last one ends. When a notice wakes Pi after its reply ended (a
  sub-agent finishing or asking, a job exiting), the run it starts streams as
  a turn, with Stop, under a divider ("Continued on its own · woken by a
  background job ending") with the notices behind What the model saw; history
  draws the same divider, and a notice no card claims is a small note with
  its text behind a tap. Opening a session while Pi works on such a run shows
  its replies once and keeps the reply before it, and Fork Session during
  such a run asks for the reply that finished before it rather than the one
  before your last message (codeg fork.234 still refuses that fork until the
  run ends). Pi's context compactions show as the compaction divider, with
  how long they took, and so do Claude Code's (0.75 and later). Needs codeg
  fork.234; with an older server nothing changes.
- More notification sounds, one sound for all notifications, and a volume
  (1.4.8). Twelve new Codeg tones: Halo, Triangle and Sonar; Woodblock,
  Bubbles and Retro; Doorbell, Kalimba, Harp, Cascade, Steel Drum and Glow.
  The picker lists the twenty tones in three sections, Chimes, Percussive
  and Melodic. Settings › Notifications › Sounds now starts with All
  notifications: the iOS default sound, None, a tone or an imported sound
  for every kind left on Default, whose row then reads "Default (All:
  Chime)". A kind can still have a sound of its own, the iOS default sound
  included (iOS Default, offered while all notifications play another), and
  a session's, a folder's or the critical sessions' sound still comes first.
  The servers get it as each kind's sound, so it needs no server update.
  Under the sounds, a Volume slider from 10% to 100% sets how loud the Codeg
  tones and imported sounds play, as a share of the iPhone's ringtone and
  alert volume; the iOS default sound always plays at that volume. iOS has
  no volume for a notification's sound, so the app plays a quieter copy of
  each chosen sound, made for that level, and the servers name the copy.
  Letting go of the slider plays the sound at the new level and sends it to
  every server; a copy no server uses any more is deleted. A tap in the
  picker plays the sound at the chosen volume too. Question notifications,
  which go through the notification service extension, play the chosen
  sound like the others.
- A session whose agent no longer has its history opens read-only (1.4.7).
  Claude Code deletes a session's transcript after 30 days without use (its
  `cleanupPeriodDays`), and a codeg server from fork.230 on says so for such
  a session instead of failing to resume it. In place of the message bar the
  session says why ("Claude Code deleted this session’s history because it
  was older than 30 days", or that the agent's history file no longer
  exists) and that it can't be resumed or forked. Above it is the copy this
  iPhone kept of the session, labelled "Copy kept on this iPhone", when it
  has at least as many messages as codeg saved (it has the tool calls too,
  and the server's empty answer never replaces it); otherwise the text
  codeg's message search saved, labelled "Saved copy · N messages · text
  only", with Try Again if it doesn't load. Nothing connects the session: no
  message, Continue, fork, Edit Message, model, mode or effort change, Talk
  or Camera Control to talk, and a message waiting to go isn't sent again by
  itself. Start a new session from this opens a new session on the same
  server, agent and folder with the saved text in its message box, under a
  line saying what it is (attached as a Markdown file when it is long), and
  after it any message this session couldn't send; nothing is sent until you
  send it. The iPhone keeps the verdict with its copy, so the session opens
  read-only at once the next time, also offline. A message codeg refuses for
  this, or an agent that says it has no record of the session, puts it in
  the same state. With an older server nothing changes.
- Notification sounds (1.4.6). Settings › Notifications › Sounds gives each
  kind of notification its own sound: questions and permissions, plans,
  reminders, finished replies, critical and idle alerts, and errors, plus
  one for every notification of a session marked critical. A session's
  long-press menu and its ⋯ menu, and a folder's long-press menu in
  Folders, have Notification Sound… for that session or folder (a folder's
  covers its worktrees). A notification plays the first that is set: its
  session's, its folder's, the critical sessions', then its kind's, and
  "Use default" says what that is ("Project: Chime"). Pick the iOS default
  sound, one of eight Codeg tones (Chime, Ping, Glass, Bell, Pop, Two-Tone,
  Marimba, Knock), a sound imported from Files, or None for a banner without
  a sound; a tap plays it, following the Ring/Silent switch as notifications
  do. Any audio file can be imported: it is converted for notifications,
  cut to 30 seconds (it says so), and can be renamed or deleted (what played
  it goes back to the default). The choices go to every saved server with
  the push registration and again when they change; the server names the
  sound in each push. A server that doesn't play them yet keeps the default
  sound, and the Sounds footer names it. Needs a codeg server with
  notification sounds.
- Move a session to another project, with its files (1.4.6). Move to
  Project… in a session's long-press menu and in its ⋯ menu lists the
  server's open projects (not the one it's in, no chats), with search.
  Pick one and the app asks the server what the move would do: the session
  and its files move to that project, and its next message rereads the
  session once; or, for an agent whose session files codeg can't move (or a
  Claude Code session whose files aren't where Claude Code keeps them, or
  whose adapter on the server is too old), it can only be listed there and
  keeps running in its folder, which the picker says, with why. Move moves
  it, a banner says where it went, the lists catch up, and a session that
  is open follows at once. When it can't move now, the picker says why in
  plain words: a reply is running, it's about to continue by itself, Claude
  Code runs it outside codeg, it's a chat or a sub-session, and so on.
  Sub-sessions it started in the same folder move with it. Every session
  now connects in the folder it really runs in, so one listed under another
  project keeps working where it ran; Session Details shows that folder
  ("Runs in") when it isn't the project's. Needs a codeg server that moves
  sessions (fork.227 or later); with an older one the item isn't there.
- A permission, question or plan card waiting on you folds down to one line,
  so you can read what's behind it (1.4.3). The chevron at the right of the
  card's header, or a swipe down on the header, folds it to a slim bar in the
  same place, with the card's icon and title, the first question (or the
  command, or the plan's first line), how many of several questions are
  answered, and a chevron. Tap the bar, or swipe it up, to open the card
  again, with what you chose and typed, and a submit under way, as it was. A
  new request always arrives open. The transcript gets the room the card gave
  up, and if it was at the latest message it stays there. VoiceOver reads the
  bar as one item with a Show action. Folding changes nothing for the agent:
  Talk asks and answers as before, and an answered question replayed in the
  transcript doesn't fold.
- A reply cut off at the model's output limit says so (1.4.2). When the agent's
  latest reply ended because the model ran out of output (with any agent),
  its end shows "This reply hit the model's output limit" with Continue,
  which sends "continue" as the Continue chip does (the chip stands aside
  meanwhile). It goes as soon as the next turn starts, is never there while
  a turn runs, and shows for no other ending. With a codeg server that says
  how the last turn ended, it also stays through reopening the session and
  through a reconnect that missed the end of the turn.
- Talk (1.4.0): a hands-free voice conversation with a session, in Hebrew
  with English terms where they're natural. Tap the Talk button at the top
  of a session (with the agent avatar), speak, and pause: a soft tick plays
  and what you said is sent; the reply is spoken while it streams, in short
  sentences, with code and details left on the screen. Talk over the speech
  to interrupt it (your words go into the running turn; the work isn't
  cancelled). Say "עצור" to stop the speech, "תחזור" to hear the last reply
  again, "תמשיך" to go on, "השתק" and "תקשיב" to mute and unmute, "סיים
  שיחה" to end, "בטל את הסוכן" to cancel the work (after "are you sure?").
  Permissions, questions and plans, also from sub-agents, are asked out
  loud and answered by voice or with big buttons; secret questions only
  say they're waiting. Long work goes to the background and its result is
  spoken when it lands. Pocket mode: lock the iPhone and keep talking
  through AirPods; the Lock Screen shows Talk with the session, a stem press
  mutes and unmutes, a double press stops the speech, a triple press repeats.
  A call pauses Talk and it resumes after. Mute by voice keeps listening on
  the iPhone for "תקשיב"; the Mute button turns the microphone off until you
  tap it. With Camera Control to talk on, a press of the Camera Control
  stops the speech and listens, and holding it is push to talk. Push to
  talk can also replace hands-free in Settings › Voice › Talk, with the
  patience, interrupting by speaking, a status phrase while the agent
  works, the agent's language and how it addresses you (the server's
  settings), the models and the Lab. The first Talk asks for its models:
  live Hebrew transcription (73 MB) and end of turn (9 MB) are required,
  the natural voice is BlueTTS (575 MB, otherwise the iPhone's voices), and
  voice typing's whisper model gives better English terms. Talk ends after
  10 quiet minutes with nothing running. Everything is heard and spoken on
  the iPhone; each Talk's timings and transcripts (never audio) go to your
  codeg server for tuning, unless Share Talk telemetry is off. Needs a codeg
  server with Talk (fork.216 or later).
- The Talk Lab (1.4.0), in Settings › Voice › Talk: compare whisper and
  the live transcriber on your own sentences, time the voice's first
  audio, test echo on the current route with each echo mode, and see what
  this iPhone offers.
- A new session is set up at once (1.3.31). Its agent button is there as soon as it
  opens, the Agent and Folder pickers show the agents and folders the server
  offered last time (kept per server) and catch up when the server answers,
  and Mode, Model and Effort (or Pi's thinking level) show the lists last seen
  for each agent on that server, so switching agents and picking their
  options waits for nothing. Options picked before the session
  starts are kept for the agent and go with its connect, so it starts with
  them; no agent is started on the server just to list them. An agent not
  used on that server yet says its options come once the session starts, with
  Load Options Now. A first message sent before the lists came goes as soon
  as they do.
- Paste files into a message (1.3.30). A file you copied in another app (a
  PDF, a Word document, a picture, a video, any file) pastes into the message
  box as an attachment, with ⌘V on a keyboard or Paste in the field's menu, the
  same way one from Files goes: a picture in the message, anything else
  uploaded and linked. The "+" menu has Paste too, for pasting without a
  keyboard; neither asks to allow pasting. Text pastes as before; a file
  copied with its name or link as text is attached without the text. The
  attachment limit and the size limits give their usual notices.
- Secret answers (1.3.30). When the agent asks for a secret (an API key, a
  password), what you type in the question card is masked, never corrected or
  predicted, and the answered question shows only "••••••".
- Select any part of a message (1.3.29). A long press on a message, yours
  or the agent's, a code block or a tool's output now offers Select Text
  beside Copy; the reply's footer offers it for the whole reply. It opens a
  sheet with the text rendered as in the conversation (headings, lists,
  links you can tap, code in monospace, Hebrew paragraphs on the right),
  where you select with drag handles, across paragraphs in either
  direction, and Copy, Share, Look Up or Translate from the system menu, or
  Select All. Done closes it. The one-tap Copy of the whole message stays.
  The same on iPad.
- Waiting for you, reminders and answers from a notification (1.3.27),
  matching the codeg server. The top of the sessions list shows everything
  waiting on you on the server: questions, permission requests and plans,
  also from sub-agents, each with its session, how long it has waited, its
  kind and what is asked. It stays live while the app is open; a tap opens
  the session (a sub-agent's parent) at its waiting card, and a question
  with a few options can be answered right in the list. A question
  notification with up to four options has them as buttons (the new
  notification service extension): tap one to answer without opening the
  app; anything else offers Open. A reminder of a question says which one it
  is ("Still waiting · 2nd reminder"). The app icon's badge counts what waits,
  across your servers, and is put right whenever the app opens. Settings ›
  Notifications has the server's reminders: on or off, when to remind,
  how often after that, and quiet hours.
- Sessions you open move up (1.3.27). The lists order by the later of a
  session's last activity and the last time you opened it, on any device,
  as the desktop does; opening a session in the app tells the server.
- Search finds sessions by their messages as well as their titles (1.3.26).
  As you type, the Search tab looks through what every session's messages
  say, Hebrew and English, beside the titles: Sessions lists the title
  matches and Messages the sessions whose messages match, each with whose
  message it was and the matched words highlighted, the session's other
  matches a tap away. Tapping a message opens its session at that message,
  lit for a moment, even far back in a long session. Message search needs a
  word of 3 or more characters; a server without it searches titles only,
  as before. On iPad the Chats filter offers "Search messages for “…”".
  Hebrew titles and excerpts read right to left.
- Attach documents (1.3.25). Files now offers any file, not only pictures,
  videos and audio: a PDF, a Word or Pages document, a spreadsheet, a text,
  Markdown or CSV file, code, an archive. A document is uploaded to the codeg
  server as it is, the same way as a video (in pieces that survive a dropped
  connection on a server that takes them), and your message links to it, so
  the agent can open it. Its chip shows its name, size and upload progress;
  one that didn't upload says why and tries again on a tap. A document over
  the server's limit (20 MB) is refused before anything is sent ("Report.pdf
  is 23 MB; codeg takes documents up to 20 MB."), as is an empty one. In the
  conversation an attached document shows as a card with its name and
  symbol, and opens in Quick Look. A picture the iPhone can't show (an SVG)
  goes as a file instead of being dropped, and a folder says it can't be
  attached.
- Expired questions, paused sub-agents and delivered sub-agent results
  (1.3.24), matching the codeg server. A question the agent asked that
  ended without an answer (the turn was cancelled, the agent's process went
  away, codeg restarted) now reads "This question expired" instead of
  "Waiting for your answer…" or an answer with no selection; a question
  the agent sent with bad arguments still shows its error. A sub-agent a
  usage limit stopped shows "Paused · usage limit" on its card and its
  status checks instead of "Failed", and turns to Done once it finishes.
  The result codeg delivers to the parent session when such a sub-agent
  finishes shows as a compact card (the agent, its status and the start of
  the result) instead of raw markup; tap it to open the sub-agent's
  session.
- Usable through connection drops, and partly offline (1.3.23). The
  session lists (Chats, Folders, Activity) are saved on the phone after
  each load, so the app opens without a network with its lists and its
  saved sessions, and the lists say how old they are ("Last updated
  14:02"). A drop never covers the screen: a small capsule under the
  navigation bar says "Reconnecting…", then "Offline · updated 3 min ago",
  then "Back online". A reply streaming on screen outlives a dead zone of
  any length: no reconnect is attempted while the phone has no network,
  one goes the moment it is back, and when the server stays out of reach
  the app keeps trying every 30 seconds instead of failing the reply after
  about 24. A socket that stops answering is noticed within seconds (a
  ping after 5 s of quiet, its pong due within 8 s, and a health check
  that tells a slow server from a dead link), and a switch between Wi-Fi
  and LTE checks the connection rather than dropping it. Saved
  transcripts and lists are written with complete file protection,
  unreadable while the phone is locked.
- Large videos and audio files, uploaded in pieces that survive a dropped
  connection (1.3.22). A codeg server from fork.191 on takes video and audio
  attachments up to 1 GB (it says so through `upload_limits`), so a video
  now goes as the iPhone recorded it, HEVC included, and is compressed only
  when it is over that limit (to H.264 at 1080p, or smaller to fit). A long
  press on the video's chip chooses Original or Compressed (H.264 at 720p, a
  quicker upload that plays in any browser); the choice is kept for the next
  video. The file goes up in pieces of 8 MB, its progress on the chip. When
  the connection drops it waits for the network and carries on from what the
  server already has; when you leave the app it keeps going for the time iOS
  allows, pauses before the app is suspended and carries on when you are
  back; a server that restarted meanwhile gets the file again from the start.
  Removing the attachment stops the upload and the server throws away what
  it had. Against an older codeg server, attaching works as in 1.3.14.
- Attach audio files (1.3.22). Files takes mp3, m4a, wav, aac, flac and the
  other audio formats; an audio file is uploaded as it is, the same way as a
  video, and shows in your message as an audio card that plays.
- A session paused on a usage limit says why and when it goes on, and can
  be continued now or left stopped (1.3.22), as on the desktop. When no
  account behind codeg's account pool can take the turn, the session reads
  "Paused by usage limits — continues at 14:30" under its title and
  "Paused · continues 14:30" in the lists. Above the message bar a paused
  session says when it continues by itself, with Cancel auto-continue (the
  turn stays interrupted, with Continue) and Continue now (the continuation
  goes out at once and may meet the limit again). A session whose
  continuations gave up or were cancelled reads "Stopped by usage limits",
  with Continue. Opening a session while every account is at its limit
  says "all Claude subscriptions are at their limit — the next one frees at
  14:30". A message the server holds back for the same reason stays above
  the message bar, "Not sent · All accounts at their limit — will resend at
  14:30", and goes by itself then, instead of waiting for a turn that isn't
  running.
- "Kept as spoken" (1.3.22). When the codeg server turns down the clean-up's
  answer (a refusal, a reply to what you said, nothing, or a cut-off answer)
  and keeps your words exactly as you said them, a small note at the
  message bar says so.

- Crash reports to your own codeg server (1.3.20), with nothing sent
  anywhere else. When the app crashes, hangs, uses too much CPU or disk,
  launches slowly, or catches an audio error it would have died of, a report
  goes to every saved server: MetricKit's diagnostics (delivered on the next
  launch), the name, reason and stack of an uncaught Objective-C exception
  (written down just before the app ends and sent on the next launch), and
  each exception the new audio guard caught. A report carries the app
  version and build, the device and iOS version, the call stack, the
  binary's UUID and load address for symbolication, and the last 100 app
  events: screens opened, dictation and the microphone starting and
  stopping, Camera Control's mode, read aloud, media playing, audio route
  changes and interruptions, and network changes; never message text, file
  names, paths, URLs or tokens. They wait on the phone until a server takes
  them (at most 50, for three weeks). On by default; Settings › About ›
  "Send Crash Reports to Your Server" turns it off and drops what is
  waiting. The codeg desktop lists them in Settings › Logs › iPhone crash
  reports.

- A sub-agent stopped by the model provider says so (1.3.21), as on the
  desktop. When a sub-agent's request is refused or fails at the provider (a
  usage-policy block, a rate limit, an overloaded provider, a rejected
  request), its card shows "Sub-agent stopped: request blocked by the
  provider’s usage policy" (or the reason that applies) in red, the
  provider's link as a link, and the provider's own message under Details,
  instead of printing that message as the sub-agent's reply. A turn that
  stops the same way shows "Stopped: …" in the same compact form. Nothing
  about the failure is changed or retried.
- Edit your own messages (1.3.16), as on the desktop. Long-press a message
  you sent: Copy, and Edit Message. The editor opens with the message as you
  sent it, its pictures beside it (they are sent again with the edit), and
  says what saving does: "Saving continues this conversation from here with
  the edited message, in place of the original", or, with Settings › General
  › "Keep the original as a separate conversation when editing" on, "Saving
  starts a new branch from here" (the original stays in the lists as "…
  (before edit)"). Save & send forks the session at the reply right before
  the message, loads the forked history in its place and sends the edited
  text there; the conversation continues from it. Editing the first message
  starts a new conversation with it on the same agent and folder, and Back
  returns to the original. A Hebrew or Arabic message edits right to left.
  Edit Message is greyed out with the reason while a turn runs ("Can't edit
  while a turn is running"), while messages wait in the queue, or while the
  reply before it is still being written; it is offered for Claude Code,
  Codex and DeepSeek sessions (the agents whose fork lands exactly on a
  chosen reply), and not at all against a codeg server without edit forks.
- Mark a session critical from the phone (1.3.16), as on the desktop: Mark
  as Critical and Unmark Critical in the long press on a session (Activity,
  Chats, a folder's list, Search) and in the session's ⋯ menu. A critical
  session has a red flag on its row and beside its title, and Session
  Details has the desktop's "Critical session" switches: Mark as critical,
  and, while it is, "Alert when a turn may be stuck". codeg then alerts
  when the session sits idle, as it already did for sessions marked on the
  desktop. The mark shows at once and is put back, with the reason, if the
  server refuses it. Against a codeg server without critical sessions there
  is no such item.
- Sessions open where you left them (1.3.16). Leaving a session scrolled up
  (Back, another tab, the app going to the background, even a relaunch) and
  coming back shows the same message at the same place, instead of the
  latest one. A session you left at its latest message opens there and keeps
  following new replies, and one opened from a notification or a link opens
  at its latest message. A reply that arrived meanwhile doesn't move the
  view: the button above the message bar says "New messages".

- Attach videos (1.3.14). The "+" menu's Photo Library offers videos as well
  as photos, the Camera records video, and Files takes movies. A video from
  iCloud downloads first, with its progress on the chip; one in HEVC, in
  another codec or over the codeg server's 20 MB attachment limit is
  compressed to H.264 MP4 (720p, or 540p, 480p or about 360p when it must be
  smaller to fit), then uploaded to the server with its progress, the way
  codeg web uploads a file that isn't a picture, and the message links to
  it. The message can be sent once the upload is done; a video that didn't
  upload says why on its chip and tries again on a tap. In your message the
  video shows as a card that plays from the server. A video too long to fit
  even at the smallest size says so and asks you to trim it.
- Pictures, videos and audio from a session (1.3.13). A file the agent
  links or names in a reply, one its tools wrote (Write, Edit, apply_patch)
  or a command made, and a file attached to your message show as cards under
  the message. A picture is a thumbnail that opens full screen: pinch or
  double-tap to zoom, Share, Save to Photos. A video is a poster with its
  length that plays full screen in the system player, with seeking, AirPlay
  and Picture in Picture. An audio file plays in the conversation (play,
  pause, scrub, its time and length) and keeps playing with the screen
  locked, from the lock screen's controls too. PDFs and office documents open
  in Quick Look, SVGs in a viewer. Videos stream from the codeg server as
  they play, so a seek fetches from the new point instead of downloading the
  file; pictures are fetched once and kept. A tapped link to such a file
  opens it the same way, and so do pictures already in the transcript and
  media files in a folder's Files tab. A clip pauses when read aloud or
  dictation starts, and read aloud stops when a clip plays. A file that is
  gone, refused or in a format the iPhone can't play says so on its card.
  codeg streams only video, so audio is downloaded before it plays (up to
  200 MB); against a server without streaming, a video's card says it needs
  a newer codeg server.
- Fork a session (1.3.11), as on the desktop. Every finished reply has Fork
  beside Copy and Read (and in a long press on its footer): the session
  continues from that reply in a session titled "[Fork] …", which opens with
  the original under it, so Back returns to the original. Fork Session in the
  session's ⋯ menu, and in a long press on a session in Activity, Chats, a
  folder's list or Search, forks the whole session: a duplicate that
  continues on its own. From a list the fork opens on top of the list. Between
  turns it is taken as codeg web takes it: the session moves to the fork and
  a new row keeps the original, under the original title. While a turn runs,
  a Claude Code session forks a finished reply (Fork Session: the latest)
  into a new session and the turn carries on; other agents fork only between
  turns, and the
  item is greyed out with "This agent can only fork between turns". A
  session with no agent running is resumed for the fork. The long press on a
  session also has Open, Pin or Unpin, Copy Title and Archive Folder. Against
  a codeg server without forking the replies have no Fork, and Fork Session
  is greyed out with "Needs a newer codeg server".
- Sessions with background work show as running (1.3.10). A session whose
  turn has ended while its sub-agents, background shells or monitors keep
  going now sits in Activity's "Running" section and counts in the Folders
  badges, and its row reads "Background · 2" instead of nothing. When that
  work wakes the agent and it runs a turn of its own, the row says "Working"
  until the agent is done; a turn held open only for background work reads
  as background rather than "Working". It follows codeg's new live
  background status on the session list. Against a codeg server without it
  the app behaves exactly as 1.3.9.
- Hebrew and Arabic messages read right to left (1.3.9), as on the desktop.
  Every paragraph, heading, list, list item, quote and table of a reply, and
  every run of lines of your own message, takes the direction of its own
  words: right-aligned, list markers and the quote bar on the right, and
  punctuation, parentheses and English terms inside a Hebrew sentence where
  they belong. A Hebrew sentence that opens with an English term, a path or
  a code span stays right to left; an English sentence quoting a few Hebrew
  words stays left to right. Code blocks, commands and JSON stay left to
  right. The agent's questions and their options, plan and task entries,
  and the prompts in a permission card follow their text too. English
  messages look as before.
- Archived folders (1.3.8), following codeg's new sidebar Archive. A folder
  archived on the desktop or from the phone (long-press a folder in the
  Folders tab: Archive Folder, Unarchive Folder, or the same for its desktop
  folder group) moves to an "Archived" group at the bottom of the Folders and
  Chats lists, closed until tapped, and its sessions leave Activity's "Last
  24 Hours" and "Earlier". Nothing about the sessions changes: they open
  normally, a running one stays in "Running" and still notifies, and a search
  still finds them. Against a codeg server without archiving the app behaves
  exactly as 1.3.7 and offers no Archive action.
- Activity lists older sessions on demand (1.3.6). Sessions not touched in
  the last 24 hours no longer simply vanish: an "Earlier" card at the old end
  of the feed (the top with the newest at the bottom) lists them 20 at a time.
- Opened sessions are kept on the iPhone (1.3.6). Opening one again draws its
  saved copy at once, pictures included, and then fetches only what changed;
  if the server can't be reached, the saved copy stays on screen. The cache
  lives in the Caches folder, is capped at 256 MB (least recently opened go
  first) and is cleared for a server whose address or token changes. Sessions
  in Activity that finish a turn are refreshed into it in the background (on
  Wi-Fi for ones never opened).

- Hebrew or English dictation (1.3.1): the new default Language, "Hebrew or
  English (automatic)", tells the two apart on the iPhone with whisper tiny
  (44 MB, downloaded with the speech model) and then transcribes with the
  ivrit.ai model in that language, leaning to Hebrew. An install that already
  has the model fetches only the new file. A language chip on the recording
  strip (Auto, עב, EN) sets it for one message. Hebrew, English and "Detect
  automatically" are still in Settings, and a Hebrew left over from 1.3.0
  moves to the new default once.
- Camera Control "Catch the first words" (1.3.1, on by default): while the
  mode runs, the microphone stands by with the last 1.5 seconds in memory, so
  a press starts with what was said as it went down. Settings › Voice ›
  Camera Control explains the orange dot. It uses the iPhone's microphone so
  AirPods keep playing in full quality, and it steps aside while a reply is
  read aloud.

- Camera Control to talk (1.3.0): with a session open and the mode on, hold
  the Camera Control, speak and let go; the message is transcribed on the
  iPhone, cleaned up if that is on, and sent to the session's agent like the
  Send button (queued or inserted into a running turn). A switch in the
  session's toolbar, remembered across launches; an indicator above the
  message bar while the camera runs for it; an explanation in Settings ›
  Voice. The volume buttons work as talk keys too.
- Dictation clean-up and translation through the codeg server (1.3.0):
  Settings › Voice › Voice Typing › After transcribing (insert as spoken,
  clean up, or clean up and translate to English), a chip on the recording
  strip for one message, and "Translating…" on the strip during the call.
  Only the transcript text goes to the server. Any failure or a 12-second
  timeout inserts the words as spoken, with a short notice.
- Activity can list the most recent session at the bottom of the screen and
  open scrolled there (Settings › Appearance › "Newest at the bottom", on by
  default). It stays on the newest session as sessions update, unless you have
  scrolled up.

- Voice typing: a mic in the message bar (tap to start and stop, or hold to
  talk) with a live level meter and timer. Speech is transcribed on the iPhone
  with whisper.cpp and ivrit.ai's Hebrew large-v3-turbo (q8_0), trimmed with
  Silero VAD, and inserted at the cursor; an optional switch sends the message
  right after. Hebrew (default), English, or detect automatically with the
  stock multilingual model. The session's folder and title bias the spelling.
  The models download on demand from Settings › Voice (875 MB, resumable,
  checksummed) from this repository's `models-v1` release.
- Push notifications from every saved codeg server: permission asked after a
  server is added (or from Settings), the device token registered with each
  server, Acknowledge / Snooze / Approve / Open actions, taps that open the
  session, no banner for the session on screen, and phone presence reported to
  the server while a session is open.
- Settings › Notifications: this iPhone's preferences on each server (turn
  finished, needs you, critical alerts, errors) and "Send test push".
- What each session is doing — Working, Needs you, Idle, Interrupted, idle with
  background tasks, paused on the usage limit — on session rows and in the
  session title.
- Insert a message into the running turn (native steering), queue messages for
  when the turn ends, and deliver at once while only background work holds the
  turn.
- A Continue chip after an agent reply, and "Continued" dividers for continue,
  resume-after-restart and limit-reset turns.
- Session Details shows the session's model, effort and mode.
- Read aloud: agent replies read on device with BlueTTS (Hebrew + English),
  a one-time 575 MB model download in the background, playback with the screen
  locked and Now Playing controls; the system voice reads until the model is
  there. Settings › Voice manages the model, voice, speed and what is read.
- Unit tests (`CodegiOSTests`) and a CI job that runs them.
- Codeg Plus fork identity: bundle id `io.ashurov.codeg`, display name
  "Codeg Plus", URL scheme `codegplus`, all set in `Config/Identity.xcconfig`.
- Push notification entitlements (`aps-environment`, time-sensitive).
- CI: a simulator build on every push and pull request, plus a manual
  TestFlight upload job (off until its secrets exist).

### Changed

- Back in seconds after a lost line (2026-12-30). When the connection to your
  server gets stuck or drops, on mobile data say, a running reply goes on
  within about a second of the network being back, and within about five
  seconds of a line that got stuck, instead of 10 to 35. Only what you
  missed is downloaded (a few kilobytes) rather than the whole running reply
  again, and large updates come compressed. The app opens a second connection
  next to one that stopped answering and keeps whichever delivers first, so
  the screen doesn't fall back to "connecting", and while there is no
  connection it tries every second and a half instead of waiting longer each
  time. The full gain needs the matching codeg server; with an older one the
  app reconnects sooner but still downloads the whole reply.

- The app feels faster (1.4.16, 2026-12-10). A message goes out at once: the session keeps its
  connection to the server open while you read and write, so sending no
  longer opens a new one and waits for it first, and the agent is started
  on the server when you open a session and connected when you start
  typing, instead of when you tap send (that took 2 to 5 s for an agent
  that wasn't running). Coming back from Control Center or the notification
  shade no longer reloads everything; only coming back from the background
  does, and Activity and the Chats list share one load of the session list
  instead of each reading it. While the server's live connection says
  nothing changed, the full list isn't read again every 25 seconds. All
  Servers' pull to refresh waits at most a few seconds for the other
  servers (their rows update when they answer), and a server that doesn't
  answer (a Mac asleep) says "Can't reach Mac" within seconds, with a
  button to switch to a server that answers, instead of a long spinner; the
  app never switches by itself. A long reply with many tool calls no longer
  keeps the phone busy redrawing them on every word.

- Activity keeps your place when older sessions load (1.3.30). With the
  newest at the bottom, tapping Earlier or Show more opens the older sessions
  above the ones you are reading, which stay exactly where they are; it no
  longer jumps to the top.
- Tapping the Activity tab goes to the newest session (1.3.30): to the bottom
  with the newest at the bottom (the top otherwise), instead of the top.
  Coming to Activity from another tab lands there too, unless you left it
  scrolled up less than a minute ago.
- Fork Session in a list leaves the original in place (1.3.30), as the
  desktop's sidebar Fork does: on a codeg server that has it, the session is
  forked into a new "[Fork] …" session that opens, and the original stays as
  it is, also while a turn runs for Claude Code and Pi. It is greyed out for a
  session with nothing answered yet, and says why when the agent can't fork.
- Fork while a Pi reply is running (1.3.22). Pi forks mid-turn since pi-acp
  0.0.34-steering.3, into a new conversation as Claude Code does. The app
  follows what the server says the session's adapter can do
  (`fork_while_running`); without that, Claude Code and Pi are offered it.
- The continuation codeg sends when a usage limit resets now also asks the
  agent to resume the sub-agents the limit stopped (1.3.22). The transcript
  draws it, and the earlier wording, as the "Continued after limit reset"
  divider, never as a message you typed.
- Checking that a message's files are still there takes one request
  (1.3.22). Against codeg fork.191 or later the app asks `stat_paths` about
  up to 200 files at once, under the session's folder, the home and the
  folder a command moved to, instead of listing each of their directories;
  hidden files are checked too. A file outside those folders, and every file
  on an older server, is checked by listing its directory as before.

- A fork shows its progress until it opens (1.3.21). From a reply's Fork,
  the session's ⋯ menu or a list row's long press, "Forking “<session>”…"
  stands at the top of the screen with a spinner from the tap until the
  fork opens (VoiceOver says it too). Only the reply it was taken from says
  "Forking…"; every other Fork and Fork Session is greyed out with "Another
  fork is in progress" meanwhile, and one fork runs at a time, so repeated
  taps can't start a second.
- Older messages come in without moving the view (1.3.16). They are brought
  in a screen and a half before the top, as soon as the scroll comes to
  rest, and the server's older pages are fetched ahead while there are still
  messages to read; the message you are reading stays exactly where it is on
  screen while they go in above it. Pictures and
  videos keep the height they will have while they load, so one landing
  doesn't push the text either.

- A message's media takes less room (1.3.14). One picture or video shows
  inline, at most 180 points tall; several files fold into one row with tiny
  thumbnails ("3 images · 1 PDF · 1 video") that opens into a list of them:
  a picture opens full screen, a video plays, an audio file plays in the
  list, a document opens in Quick Look. Hebrew lays the row out right to
  left. A file attached to your message shows inside your message, in place
  of its link.
- The mode and every agent option can be changed while the agent works
  (1.3.7), as on the desktop: switch from Plan or Manual to Bypass
  permissions mid-turn, also while a permission card waits, or change the
  model or effort. The pick applies to the running turn at once; a change
  the server or the agent refuses goes back to what the session is on, with
  a message saying why. Only the branch stays locked while the agent
  responds. A permission card raised before the switch still needs an
  answer (the desktop does the same) and says so.
- The options sheet follows the session live (1.3.7): when the agent leaves
  plan mode after an approved plan, or the mode or model is changed on the
  desktop, the phone shows it at once.
- Long sessions open with their latest 120 turns (1.3.6), and earlier ones load
  as you scroll up, instead of downloading the whole transcript each time:
  8.7 MB became 1.0 MB for a 1,700-turn session with pictures. Refreshes after
  a turn, on returning to the app and on reopening fetch only the turns that
  changed, and reload from the end if the server rewrote the history.
- Pictures in a transcript are decoded off the main thread and scaled to the
  screen (1.3.6), so scrolling onto a large screenshot no longer stutters.
- A notification or a link opens its session on the tab you are on (1.3.6),
  so Back returns to Activity (or the list you were in) rather than to Chats;
  from Settings it opens on Activity. The app reopens on the tab you left.
- A Chats folder's full list opens as a screen of its own (1.3.6), so Back from
  a session opened there returns to it.
- The ✕ on the Camera Control pill (1.3.3) only hides the pill now: it folds
  into the mic's badge at once (or hides a pause or failure report until the
  status changes) and the mode stays on. The toolbar button turns it off.
- The recording strip has two rows (1.3.2): the dot, a timer that never
  wraps, the level meter and cancel on top; the chips below, wrapping onto
  another line at large text sizes. While recording, the mic button is the
  one control that ends it (a paper plane when it sends, a check mark when
  it goes into the message bar), and Send or the agent's Stop is dimmed and
  inactive, so a reach for "stop" can't stop the agent.
- The "after transcribing" chip on the recording strip is the setting
  (1.3.2): picking "To English" there keeps every later dictation in English
  until it is changed again, and the chip is filled while clean-up or
  translation is on. The language chip stays for one message.
- The "Hold the Camera Control to talk" pill shows for 4 seconds when the
  mode turns on or a session opens with it on, then folds into a small
  shutter badge on the mic (1.3.2). It opens in full again while the camera
  is paused or failed, with the reason.
- Every audio session activation goes through one owner (1.3.2): a
  recording that starts while the Camera Control's microphone stands by
  records from it without activating again, and a failed activation is
  retried once after a clean deactivate.
- Session lists are easier to read: each session is its own card (inset rows
  inside the Chats folder cards) with the title on up to two lines, the agent,
  the folder, the time and a status tag, and a press highlight. A row in a
  Chats folder card opens that session instead of the whole card. The session
  you came from is outlined. VoiceOver reads each row as one element.
- A dictation cut short by a call or Siri goes into the message bar without
  being sent, even with "Send right after transcribing" on.
- Haptics play while the microphone records.
- The fork's Apple Developer team is committed in `Config/Signing.xcconfig`;
  `Config/Signing.local.xcconfig` can still override it.
- Archive, export and upload moved into `scripts/archive.sh`, shared by
  `scripts/release.sh --archive` and CI.

### Fixed

- Pinning or archiving a session in the moment a list had just loaded could
  jump back until the next refresh (2026-12-31).

- A permission or question answered on another device while the phone was
  offline no longer stays on the phone after it reconnects (2026-12-30).

- A request shows right away when you open its session (2026-12-30). After a
  tap on a "needs your permission" notification the card could take minutes on
  a slow connection: it came last, after the transcript and everything the
  running turn had done so far. It is now asked for first, on its own (30 to
  50 KB in the longest sessions instead of about 1 MB), and can be answered
  while the session still loads. Questions and plans too. The app's other checks on a running session no longer
  download its whole reply either.

- Pictures and videos a reply names show right after the app opens
  (2026-12-29). A reply loaded in the background is kept without its
  session's folder, and until the whole session and the folder list had
  loaded, on a weak connection for minutes, no media showed at all. The
  session's own folder is used at once now, files named by their full path
  need none, and when the server is slow to say whether a file is there its
  card shows after three seconds.
- The row under a reply stays on one line (2026-12-29). "Read" broke over two
  lines and only the first letter of the model's name showed. The name shows
  when all of it fits, and the token count goes before anything is cut.
- Code in a reply that also has a quote is shown whole (2026-12-28). The
  quote's bar took some of the height a taller code block needed, so the
  block's last lines were missing, with "…" at the end.
- A refused change on Usage & Subscriptions is easy to read (2026-12-19).
  "That didn't work: …" and the other notices after a change now show in an
  opaque banner below the screen's content, in the normal text color with a
  colored icon and edge and a close button, instead of red text on a tinted
  glass drawn over the cards' bars.
- Turning an agent on or off, or saving it, no longer resets its model
  provider binding (2026-12-19). These saves now send back the provider's
  format and the binding's model value as stored, so a bound agent keeps
  them (Antigravity's reasoning levels, Claude Code's model slots) instead of
  falling back to the provider's default format with no model value.
- Start a new session from this no longer leaves out the saved text right
  after a message is refused (1.4.16, 2026-12-10). When a message couldn't be sent because the
  agent no longer has the session's history, the screen turned read-only at
  once but took the saved copy for an empty one until the server said how
  much text it had saved: for that moment the saved copy read "codeg kept no
  text of this session.", Start a new session from this was enabled, and
  tapping it moved the unsent message into a new session without the
  earlier conversation. If that question to the server failed, the screen
  stayed that way. Now the saved copy shows as loading and the button waits
  until the server has answered and its saved text is in; a question that
  fails shows "Couldn't load the saved copy" with Try Again.
- A message edited on the desktop shows here as edited (1.4.15, 2026-12-06). codeg
  can now edit a sent message in place where the agent rewinds its session:
  the edited message and every turn after it are replaced in the same
  session, so the conversation gets shorter. The iPhone took any shorter
  transcript for a server that hadn't caught up yet, so it kept showing the
  replaced messages, without the edit, until the conversation grew past its
  old length, and a reply finished here was added after them. Now a shorter
  transcript whose turns differ from the ones shown (each turn's exact time,
  which an edited message never shares with the one it replaces) takes their
  place: on opening or coming back to a session, after a turn, and in the
  saved copies of Activity's sessions. A reader scrolled up gets New
  messages for what replaced them. A transcript that only lacks the latest
  turns is still a server catching up and changes nothing, so in the moment
  between the edit and the edited message reaching the agent's history (or
  when that message fails) the conversation still shows as before.

- A server that doesn't answer no longer leaves a message hanging (1.4.13,
  2026-11-30). On mobile data the link to the codeg server can go one-way for
  minutes: the iPhone's requests reach it, its answers never come back. A
  message sent then showed as on its way for up to two minutes before it came
  back as not sent, and nothing sent it again when the link recovered. Now a
  send that has heard nothing from the server for 3 seconds asks whether the
  server is there (a small request on a fresh connection), and with no answer
  within 5 more seconds the message waits above the message bar as "Not sent ·
  Can't reach <server> — will send when it's back". It goes by itself the
  moment the server answers (it is asked every few seconds meanwhile), under
  the same id, so a message the server already had is not run twice; a message
  written meanwhile waits behind it. A slow agent is not a dead link: while
  the server answers, a send waits as long as it takes. The session's live
  connection is checked every 12 seconds when idle (was 20) with its answer
  due within 6 (was 8); after a change of network it must answer within 4
  seconds or it is replaced at once; and a connection that dropped opens no
  new one until the server answers, then one at once. Dictation clean-up gives
  up within seconds with "Can't reach <server>. Kept as spoken." instead of
  waiting out its 12 seconds.

- A Grok permission mode stays with the session it was picked in (1.4.13,
  2026-11-27), as in codeg's web client. A mode picked in one Grok session
  was saved as Grok's default for new sessions; now it never is, and one an
  older build saved is ignored, so a new Grok session starts in the mode its
  Grok settings launch it in. A mode picked in a new session before it
  connects is set on the session once it does, since the connect can't carry
  it, and the next new session's options show the mode a new session starts
  in, not this session's pick.

- The prompts codeg sends to pick sessions back up after a restart show as
  dividers again (1.4.7). codeg fork.230 also resumes a session whose turn
  had finished but whose background work (sub-agents, background shells,
  monitors) the restart stopped, and both of its resume prompts can end with
  the list of what was stopped. The app recognized the prompt only by its
  exact text, so these showed as long messages of yours. They are now
  recognized by how they start, as on the desktop, and a message that only
  contains the prompt stays a message. The divider says "Resumed after
  restart", or "Resumed after restart · background work was stopped", and a
  tap opens the list of what the restart stopped. The dividers' words are in
  Simplified Chinese too now.

- Opening a session from a notification says when its transcript is being
  brought up to date (1.4.5). The session opens at once on the copy saved on
  the iPhone, which can be minutes or hours old, and for a long session the
  server's copy could take several seconds to replace it, with nothing on
  screen saying so: it looked stale and stuck. Now "Updating…" shows at the
  top of the transcript while a saved copy, or the one a session kept from
  earlier, is brought up to date (after half a second, so a quick update
  passes without a flicker), and goes once the server's copy is in. If it
  can't be read, "Couldn’t update" with Try Again says so, and it tries
  again by itself when the network comes back. The transcript no longer
  waits for the folder list, which could come later. VoiceOver reads both.
  A notification still opens at the latest message, with a question or
  permission card above the message bar. codeg itself now reads a pushed
  session's transcript ahead of the tap, and no longer holds a session's
  read behind other writes, so the update is also quicker.

- Changing the model, mode or effort right after opening a session no longer
  starts a new, empty agent session for it (1.4.4). A session opened from its
  saved copy shows at once, before the server has said which agent session
  it holds, and a change made then connected without the session's id: the
  server opened a brand-new session, and the next message went to an agent
  with none of the conversation's history, which moved to a row of its own.
  Every connect for a session the server has (a message, Continue, Talk, a
  change of model, mode or effort, a fork) now waits for the server's word
  on its session, also when the saved copy named one (a fork elsewhere may
  have moved it since), and asks for it itself when the load didn't bring
  it. A change made meanwhile shows as being applied and goes once the
  session is connected. A session the server says has no agent session yet
  starts one, and a new session still starts its agent at once, as before.

- Talk reports its timings again (1.4.1). A Talk that ended with the iPhone
  locked (pocket mode, by voice or after 10 quiet minutes) sent no
  telemetry and left the session in Talk mode on the server: the app
  stopped its audio first, and iOS suspended it before anything went. Talk
  now keeps its reports on the iPhone and holds a few seconds of background
  time before the audio stops; the reports go to the session's server, and
  only there, while Talk mode is turned off, and any that didn't go
  (offline, the server down) go the next time the app comes to the front.
  A long Talk's reports are cut into parts small enough for the server,
  which refused a part over 1 MiB as it stores it.

- A reply split by a message you sent into the turn no longer shows its
  first half twice after the app reconnects to the running turn (1.3.29).
  The copy of the reply the agent had saved so far is now hidden from the
  turn's own prompt, as the server marks it, not from your message in the
  middle of it.

- Tapping a notification, or one of its buttons, no longer ends the app
  (1.3.28). The crash reports from 1.3.27 were all this one: iOS 27.2 wants
  a notification response reported as handled on the main thread, and
  1.3.27 reported it from a background thread. The app now does the work on
  the main thread and reports there, once. A button that reaches the server
  (an answer, Approve, Acknowledge, Snooze) gives up after 8 seconds, so iOS
  hears back in time, and an answer that didn't go through posts "Already
  handled" as before. The call holds background time, so it still goes out
  when iOS opened the app in the background just for the button.

- An H.264 `.mp4` over the size limit (one from Files, say) couldn't be
  compressed (1.3.22): its compressed copy was written over the original,
  so the export failed. Compressed copies now go to a folder of their own.

- The app no longer crashes when the Camera Control's standby microphone
  starts (1.3.20). Every crash TestFlight reported from 1.3.2 to 1.3.14 was
  this one: `installTap` on the microphone raised an Objective-C exception
  (SIGABRT) right after the session was activated for standby, because the
  one audio engine the recorder kept for the app's lifetime still held the
  input formats of the route it last ran on, and read aloud, a video or
  AirPods switching profile had changed the route since. Every cold start
  of the microphone now builds a fresh engine, checks its input formats
  against each other before installing the tap, and runs every AVFAudio call
  that can raise through a guard that turns the exception into an error: the
  standby retries, and a recording shows "Couldn't start the microphone: the
  audio system refused the request, try again." instead of the app ending.

- Read aloud no longer risks the same crash when a route change stops its
  engine mid-reply (AirPods put in or taken out): it starts the engine again
  before scheduling or playing audio, keeps playing after the change, or
  stops cleanly.

- A message is never lost before the server has it (1.3.19). A send that
  fails (no network, a timeout, a server error or restart) waits at the
  front of the queue above the message bar, marked "Not sent" with the
  reason, instead of going back into the message bar, where it was lost when
  another message was already being written. It goes again by itself once
  the server answers, under the same client id, so a send whose answer was
  lost is not delivered twice (the codeg server answers the repeat as a
  duplicate). The queue and the messages on their way are kept on disk per
  server and conversation: closing the screen, a killed app or a restart
  brings them back when the session opens again. A message the server
  refuses waits for Send now. Inserts into a running turn are kept the same
  way.

- The transcript jumped (1.3.16). Each page of older messages pushed the
  view down by its own height, so the message being read went off screen and
  more pages followed, and opening a session, coming back to it (also from
  another tab or from a fork opened over it), the app returning to the
  foreground and a reconnect to a running turn all scrolled to the latest
  message, even for someone reading higher up.

- Media cards for files that were never there (1.3.14). A reply whose
  commands worked in another folder showed a column of cards that said "The
  file is no longer there", some for names that aren't files at all
  (`f.png`, `-short.png`, `l.pdf`). Names were taken from the commands'
  own code (Python f-strings, `$f.png` in a shell loop, sed expressions,
  dictionary keys) and bare names were looked for in the session's folder
  instead of the folder the command had moved to. Now a card shows only for
  a file the agent wrote (Write, Edit, apply_patch), linked, named in full
  (`/…` or `~/…`) or that a tool printed it saved; a relative name is
  resolved only against the `cd` its own command starts with. Before a card
  shows, the server is asked whether the file is there (one listing per
  folder) and a file that isn't doesn't show; only a file the reply itself
  wrote and that has since been deleted is listed, as deleted.
- A message sent into a running turn stayed above the message bar (1.3.12).
  One delivered into a turn held open for background work, or with "Insert
  into current turn", sat in a strip there until the turn ended, while the
  agent's answer to it streamed into the conversation above it. A Camera
  Control recording is sent the way Send sends, so one made while background
  work held the turn ended up there too. Once the agent has the message, it is
  now in the conversation, inside the reply where the agent took it, marked
  "Sent during the turn", with the answer after it, as on the desktop; when the
  turn ends the server's copy takes its place, so it shows once. Only a
  message still on its way, or one waiting for an agent that reads its notes
  through its feedback tool, stays above the bar. A message sent into the turn
  from the desktop shows too, and a reconnect or a return to the app keeps
  each message where it was.
- Coming back to the app after a reply that failed or was cancelled could
  show your message twice (1.3.12): the reply was dropped but its message
  stayed beside the server's copy. Both are now kept until the server's copy
  replaces them.
- A mode or option change that failed during a turn (from the phone or the
  desktop) ended the reply on the phone as an error (1.3.7). Such errors
  (`set_mode_failed`, `set_config_option_failed` and the other per-action
  ones) are now a notice and the turn goes on, as on the web client.
- Turning a Plus or Pro Max iPhone to landscape left the open session, closed
  and reopened its connection, and switched the app to the iPad's three-column
  layout (1.3.6). The iPhone now keeps its tabs in every orientation, and the
  session keeps its place, its draft, its running reply and its connection.
  Lists keep their scroll position and filter.
- Pictures a tool returned never showed (1.3.5): the drawings an agent
  rendered and read back, the screenshots it took. The transcript, the live
  stream and a reattach's snapshot all carry them (`images` on a tool
  result or tool call); each now shows right after its tool's card, and a
  live reply keeps showing them through later updates and into the
  transcript.
- A session opened while its turn ran could hide part of its history (1.3.5).
  The live turn rebuilt from the snapshot stands in for the persisted copy
  of the running reply; it now does so only while it holds every tool call
  and picture of that copy, so a trimmed snapshot, or a prompt not yet in the
  transcript, never hides a reply (the previous one included). The 50-turn
  window counts back from the running reply's prompt, so a long running
  reply no longer pushes the rest of the history out of reach, and "Show
  earlier messages" at the top loads older turns when the screen is too
  short to scroll.
- The event socket now tells the server it takes 64 MiB frames
  (`codeg-max-frame`), so the server stops shrinking frames for it (1.3.5).
  A frame an older server did shrink (`frame_cut`) makes the session reload
  its transcript instead of keeping the incomplete copy, and an image sent
  by reference (`data_ref`) loads from the server.
- "Network error: The operation couldn't be completed. Message too long" on
  send (1.3.4). The event socket kept `URLSessionWebSocketTask`'s 1 MiB frame
  limit, and codeg sends bigger frames (a background-activity update re-sends
  a whole growing turn; an attach snapshot carries a long turn's output). A
  frame over the limit killed the socket while a send was attaching, and the
  send was rolled back into the composer with that error. Both sockets now
  accept 64 MiB frames, and a socket that drops during a send's attach is
  opened again (three tries); if it still won't attach, the prompt goes
  anyway and the stream recovers once the turn runs. A dropped socket never
  fails a send.
- A prompt or a message into the running turn whose response was lost (a
  timeout, a dropped LTE connection) was reported as failed and handed back,
  even when the server had it (1.3.4). The app now asks the server first: a
  prompt counts when the stream echoed its client message id or the
  connection's snapshot runs it; a message into the turn counts when the
  snapshot lists it. Messages into the turn wait up to 90 seconds (was 30).
- Sending while a turn the screen didn't know about was running gave "A turn
  is already running" and handed the message back (1.3.4). It is queued now,
  and the screen attaches to that turn so the message goes when it ends.
- A session could show "Working" when opened while the session list said
  idle (1.3.4). Output the agent produced after its turn ended (woken by a
  background task) was read as a running turn. A turn runs only while the
  connection is prompting or a card waits, as on the list, the server and the
  codeg web client.
- A turn that ended while the event socket was down stayed "working" for
  good, with queued messages stuck behind it (1.3.4). A reconnect that finds
  no turn running now settles it and sends the queue.
- A socket that dropped before the first snapshot of a session opened while
  its turn ran left the screen unattached (1.3.4); the attach is retried.
- "Couldn't start the microphone: Session activation failed" stayed above a
  recording that worked (1.3.2). Microphone and audio errors now say what is
  wrong with Apple's code ("a call or another app is using the audio
  (!pri)"), the log records the domain and code, and a recording that starts
  fine clears the old error.
- After a call or route change interrupted a recording made from the Camera
  Control's standby, standby never restarted and later recordings heard
  nothing (1.3.2).
- The recording strip broke at larger text sizes (1.3.2): the timer wrapped,
  the level meter ran over the language chip and Send became a tall pill.
- Filled chips on the recording strip used white text, which disappeared on
  the light accent in dark mode (1.3.2).
- The queued-messages box was wider than the message bar (1.3.2); it now
  lines up with it.
- English dictation came out in Hebrew (1.3.1), because the only Hebrew
  setting forced Hebrew.
- Camera Control messages lost their first words (1.3.1): the recording now
  starts from the pre-roll, the VAD trim keeps 300 ms before the first speech,
  and the log shows the time from the press to the first live audio.
- A queued message's "⋯" menu often didn't open (1.3.1): its button is now a
  44-point target, the menu lists the same items while the turn streams ("Send
  now" is disabled instead of hidden), and the rows only redraw when the queue
  changes. Each row also has an ✕ to remove it in one tap, and a long press
  opens the same menu.
- Unknown and custom agent types no longer decode as Claude (upstream #4).
- The live stream recovers after a drop or backgrounding, and the session
  resyncs when the app returns to the foreground (upstream #10, #17).
- Expert Skills use endpoints that exist on codeg-server (upstream #15).
- The transcript keeps its bottom pin across keyboard and layout changes
  (upstream #16).
- The event WebSocket keeps the server URL's base path (upstream #19).

## [1.0.1] - 2026-07-07

### Added

- **New agent types** — CodeBuddy, Kimi Code, and Pi.
- One-command release automation: `scripts/release.sh` bumps the version, files
  the release notes, tags, pushes, and creates a GitHub Release (with an
  optional `--archive` App Store Connect upload leg).
- This `CHANGELOG.md` as the home for version notes.

### Changed

- The app version is now single-sourced from `MARKETING_VERSION` /
  `CURRENT_PROJECT_VERSION` in `project.yml`.

### Fixed

- Streaming no longer rebuilds the entire transcript on every token, keeping
  long sessions smooth.
- The pending approval card is restored after a mid-turn stream reconnect.
- `Info.plist` no longer hardcodes `CFBundleShortVersionString`, which had
  silently overridden `MARKETING_VERSION` so version bumps didn't take effect.

## [1.0.0] - 2026-06-07

### Added

- Initial Codeg for iOS release.
