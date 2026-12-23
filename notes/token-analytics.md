# Token analytics

What the Analytics page counts, where its figures come from, whose account
each conversation goes under and what the API price stands for. Read this
before changing `TokenUsage.swift` or `TokenUsageView.swift`.

## Where the tokens come from

Claude Code writes the `usage` of every answer into the transcript of its
session, `~/.claude/projects/<encoded cwd>/<session>.jsonl`, and a subagent's
into `<session>/subagents/agent-*.jsonl`, whose lines carry the parent's
session id. Every copy of Claude Code on the machine writes there, the ones
inside profiles included, so one walk covers the Code tab of every Claude and
Claude Code in a terminal. The Chat tab keeps nothing on the machine and is not
counted; the page says so rather than implying a total.

This is how the token tools people already use work (ccusage, and the menu
bar apps built on the same reading), so the figures can be checked against
theirs. OpenUsage, the other one usually named, reads nothing local: it shows
the plan's limits from the service, which Graft already does in the menu bar.

## Counting each answer once

Measured on the development machine on 29 November 2026, over 400
transcripts: 65,058 lines carried a usage, and they were 22,334 answers.
Claude Code writes an answer once per content block — the reasoning, the text,
each tool call — and every one of those lines repeats the usage. The copies
do not always agree: in 1,788 answers the early lines carried an output of a
few tokens and only the last the real figure, 6 against 1,220 in one of them.
ccusage keeps the first copy of each and undercounts those, which is an open
issue there; the page keeps the copy with the largest output
(`TokenTranscript.keep`).

4,818 of the answers were in more than one transcript. A fork, a side chat or
a resumed session starts with a copy of the conversation so far, ids and usage
included, so counting per transcript would have counted a fifth of the
answers twice. The key is the message id and the request id together, hashed,
and it is matched across every transcript (`TokenLedger.answers`). A copy
that is the same everywhere stays with the transcript that was there first,
which is the one it was written in. The copies also keep the entrypoint of
whatever wrote the original, so a conversation forked or resumed in a terminal
starts with lines that say `claude-desktop`; each answer is attributed by its
own line's entrypoint, never by the file's first.

## Reading it all

The same machine had 1,067 transcripts, 4.7 GB, of which the 185,000 lines
carrying a usage were 695 MB. The reader looks for `"usage":{` with `memmem`
rather than splitting every file into lines, and parses only the lines it
lands in; a user line that quotes a subagent's usage is parsed and dropped, since
only an `assistant` line is an answer. What it found is kept in
`~/Library/Caches/graft.claude-graft/token-usage.json` with how far each
file was read, always at the end of a line, so later readings parse only what
was appended. Transcripts only grow; one that shrank was written again and is
read from the start. A line still being written is left for the next reading.

Timestamps are read by hand rather than with `ISO8601DateFormatter`, which
took 33 µs a line in a mac3 VM, seven parts in ten of the whole reading. With
that, 150,000 usage lines of 3.5 KB each (854 MB in 500 transcripts) took
2.1 s to read the first time with the files already in memory and about 5 s
from the VM's disk, against 8.6 s before; parsing the JSON is most of what is
left. A gigabyte with almost no answers in it took 0.8 s warm and 9 s cold,
all of it disk. Opening the page after a relaunch reads the cache alone,
0.07 s. The development machine's 185,000 usage lines come to roughly 3 s
of parsing plus the disk.

## Switching periods

Every reading makes the report of all four periods in one pass
(`TokenReport.make(_:periods:)`), and the period menu only shows the one
already made, so a change never waits on a reading or a rebuild. Worked out
per answer, the price and the model's name cost most of the time; they are
now worked out once per model, and the day once per quarter hour (every time
zone's offset is whole quarter hours). Measured on the development machine on
13 December 2026, 171,000 answers: one period took 0.2 to 2.4 s the old way,
all four take 0.2 s now, with reports identical to the old code's.

The session records the attribution reads are mostly connector settings:
2,760 of them came to 1.3 GB and 8 to 13 s of parsing. What each said is kept
in `session-records.json` beside the token cache, against the file's date and
size, so the first opening after a launch takes 0.4 s for them instead.
Opening the page after a relaunch then took 4.4 s instead of 19.5 s; most of
what is left is decoding the 20 MB token cache and walking 9.2 GB of
transcripts for their sizes.

## Savings

The Personal and Team tabs lead with the same four figures
(`FigureTiles`):

- **Usage at API prices**: the API price, below.
- **Paid for seats**: the accounts times the seat price, for the period. The
  seat price comes from the team figures (`GRAFT_SEAT_PRICE` on Vercel,
  $125 a month until set), since Graft can read a plan's name (the command
  line's says "Ultra") but not what it costs.
- **Extra usage avoided** (`TokenSavings`): the API price of every answer
  Graft relays while the pool's accounts together have used more than one
  account holds: their 5-hour windows added up, their weeks added up, or the
  asked model's weeks (Fable) added up, past 100%, as the last readings say
  (`PoolPolicy.overOneAccount`). Each account counts once, however many
  members sign in to it (a Claude and the command line on one account).
  Every account is taken as the same size, since everyone has their own
  accounts and none are shared. It measures what one account alone would
  have paid as extra usage. Lila chose it on 17 December 2026 (3.0.20). It
  replaced the 3.0.17 rule (any one account full: 98% of a 5-hour window,
  99% of a week), which left a 99% account still in use overnight counting
  nothing; that one had replaced a narrower rule (only answers another
  account gave while the first account in Graft's order was full).
  Everything is counted from 17 December 2026 (`FallbackLedger.countsFrom`
  in the app, `EXTRA_FIRST_DAY` on the site); days before a Mac updates
  follow the 3.0.17 rule, which counts a subset. The relay records each
  such answer as it delivers it, `<seconds> <request id>` in
  `ClaudeGraft/fallback-answers.log` (`FallbackLedger`), and a `start` line
  each time it starts. The app prices each recorded answer from its
  transcript line, matched by `requestId`, which is the service's
  `request-id` header.
- The refresh shows its figures before the token cache is written: the
  cache holds every answer (25 MB on a busy Mac, about 5 s to write), so
  `TokenLedger.saveIfDue` writes it after, at most every 5 minutes. It
  reads on a user-initiated queue: on a utility one macOS held back the
  walk over the transcripts' folders while the disk was busy, 290 s
  instead of 1 s.
- Nothing is counted from before the first `start` line: whether an account
  was full at the time was never kept, and every way to
  rebuild them was an estimate (below). A period that begins earlier shows
  "Since <day>" under the figure, and the Team tab names the first day any
  Mac recorded.
- Chat is not counted. It never goes through Graft, so it is neither moved
  nor saved.
- **Net savings**: extra usage avoided less the seats over the days it
  covers (Lila, 17 December 2026), to the right of it, with Paid for seats to
  its left. A "Saved vs. API prices" tile (use minus seats) was dropped on
  13 December as unclear. On the Team tab, seats are paid only over the days the figures
  cover, since they start on 1 December.

Before 3.0.15 the figure was use beyond an estimated cover of one account
a week, measured from each account's share of its week. Anthropic's weekly
percentages weigh models differently, and Fable has its own week, so there is
no one dollar value for a week, and the estimates ranged from $25 to $32 a
week for the same accounts. Those figures are dropped on the server.

An earlier "Saved with Graft" counted everything the secondary accounts
answered. That overstated it: with secondaries spent first, much of it fitted
in the main account, and the seats cost money.

## The team figures

Once an hour `TeamReport` sends `site/api/report.js` a payload (version 4)
that names nobody: a random id made on the Mac, Graft's version, each day
since 1 December 2026 (at most 62) with its API equivalent, tokens and extra
usage avoided (none on a day before recording began), the day recording
began, and each account's role and plan under a truncated SHA-256 of its
id, so an account two people share counts once. The server keeps extra only
from version 4, as `fallback`; the estimates versions 2 and 3 sent are
dropped. The endpoint keeps only
those fields (`site/lib/report.js`), drops any day before 1 December, and
deletes stored months before it; the rest goes into a private Vercel Blob
store per install and month. `site/api/team.js` returns every day since the
start, so each Graft adds up whichever period the Team tab shows, and `/team`
shows the same as a page. Both are open to anyone: the figures are anonymous
company totals, and the repo is public, so a key in the app would protect
nothing. Graft 3.0.10 and 3.0.11 send version 2, with seven days and no extra.

## Whose account

A transcript does not say who paid. The `ownerAccountUuid` on its
`bridge-session` line is the command line's login whichever Claude did the
talking ([session records](session-records.md)), so it is never used. The
account comes from what Graft knows, in this order (`TokenAttribution.account`):

1. A session whose entrypoint is `claude-desktop-3p` came from a Claude set up
   for another provider and belongs to no account.
2. A conversation shared usage answered goes under the account that answered
   it last: the relay's `servedBy`, or `holders` in `usage-sharing.json`. That
   file keeps only the newest 256, so the cache remembers every holder it has
   seen. A conversation that moved part way, because its account ran out, is
   counted wholly under the second.
3. Otherwise the account folder its record sits in,
   `claude-code-sessions/<account>/<org>/local_*.json`, and the same for the
   sessions a record lists in `priorCliSessionIds`. A profile writes records
   only under its own account. A grafted Claude writes none, and the sweep
   files them under the command line's account, so a grafted Claude's own
   conversations are counted there: a known gap, not yet worth a ledger of its
   own.
4. Any other entrypoint — `cli`, the SDKs, front ends that run Claude Code —
   pays with the command line's login, `oauthAccount` in `~/.claude.json`.
5. What none of these places is listed as not matched, never guessed at.

On the development machine that placed 421 of the 595 transcripts with answers
by record, 62 by holder and 46 by entrypoint, and left 66 unmatched, 65 MB of
the 2.5 GB those transcripts held.

Accounts are rows by uuid, so two Claudes on one account share a row, named
after both: they are one allowance.

## The API price

`TokenPricing.table` holds Anthropic's published API rates as of December 2026,
written into the app rather than fetched: nothing on the page goes out. Cache
writes are 1.25× the input rate for five minutes and 2× for an hour; reads
have a rate of their own per model, a tenth of input on most and less on the
newest. Fast mode doubles the rate on the models that list a fast price, and
Haiku 5.5 costs five times as much once a prompt passes 100K tokens. Left out:
the long-context rate older Sonnets charged past 200K, web search fees and
batch discounts. A model from another provider is counted and not priced, and
the page says how many tokens that leaves out.

When Anthropic's prices change or a model comes out, change the table and
`asOf` with them: a Claude model missing from the table counts for $0, in extra
usage avoided too. Opus 5.6 did on 22 December 2026, the day it was first used. The
figure is what the same tokens would cost on the API, never what a plan
charged, and the page says that too.

## What has been seen working

On mac3 (macOS 27.2, arm64), 30 November 2026, on main at `3514dcc` with the
page added: the suite passed 1,919 of 1,919 and the layout check 4,348 of
4,348 in English and Russian, light and dark, with the page drawn from a
sample of four answers: one on the signed-in account, one on a lent account
by holder, one on a second Claude by its record and one matched to none.
The figures on the page have been checked against the transcripts only on
the development machine, by a reading outside the app; the app itself has not
yet shown them from a real machine's own history.
