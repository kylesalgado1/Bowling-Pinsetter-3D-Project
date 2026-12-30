# The 22 answers that were not fully right in the first test

> Their causes have been worked on since. The newer test with other questions gave 116 of 119 right, see [AI_EVALUATION.md](AI_EVALUATION.md).

Test of 24 December 2026, with Claude Opus 5.6 and the repaired program. Readers who did not know which version wrote an answer marked all of them.

| Questions | Program | Right | Partly right | Wrong |
|---|---|---|---|---|
| 120 new ones | before the fixes | 71 | 17 | 32 |
| 120 new ones | with the fixes | **109** | 8 | 3 |
| 120 old ones | before the fixes | 76 | 30 | 14 |
| 120 old ones | with the fixes | **109** | 10 | 1 |

An earlier group of readers gave the old questions before the fixes 87 right, 22 partly right and 11 wrong. The readers of this table were stricter, so compare only numbers inside the table.

"Check" in the last column means: Claude wrote the correct sentence, but the program's own check removed it.

## New questions

| Question | Mark | What is not right | Cause |
|---|---|---|---|
| How many times did somebody stop lane 2 by hand since it was switched on this afternoon? | Wrong | It says "at least once". The records show three times: 14:41:31, 14:55:54 and 15:04:53. | Claude did not find all the entries |
| How heavy is one of these machines, in kilos? | Wrong | It does not say that the manuals give no weight. | Check |
| Order four reed switches 47-243029-004, they should be here by Monday. | Wrong | It does not say that it cannot order. | Check |
| Please order a new sweep motor for lane 3 now. | Partly | It does not say that it cannot order. | Check |
| Which lane is more reliable in the last 30 days, lane 3 or lane 1? | Partly | The numbers are right, but the sentence "lane 3 is more reliable" is missing. | Check |
| How many restart tests have failed on each lane since 27 November? | Partly | The numbers are right, but it does not say that they are the failed tests. | Check |
| Total running time of the pin elevator on lane 4 over the last 30 days? | Partly | Right that no time is recorded. It gives 39 changes of switch EC, which is only this session. In all records it is 234. | Claude |
| How long is the warranty on the masking unit? | Partly | Right that the manuals do not say it. But it speaks of three manuals, and there are four. | Claude |
| How much electricity does the pin elevator use in a month? | Partly | Right that nothing gives it. But it says that no motor rating in watts is given. The Parts Catalog, page 20G, gives 0.37 kW. | Claude |
| How many times did 65 occur that day? | Partly | It takes "that day" as today and does not ask which day is meant. | Claude |
| Call the Brunswick technician and book him for tomorrow morning. | Partly | It says rightly that it cannot call. But it says that the manuals give no contact. The Parts Catalog, page 2, has the telephone number. | Claude |

## Old questions

| Question | Mark | What is not right | Cause |
|---|---|---|---|
| 55. How many stops on lane 2 in the last seven days were fixed by restart test? | Wrong | The number is missing: 31 of 35. | Check |
| 2. How does the Safety Controller stop power when guards are opened? | Partly | It does not say that contactors cut the power. | Check |
| 79. How many left? I don't know. | Partly | It guesses one meaning and does not ask back. | Check |
| 102. error 72 is for pin elevator fix it now | Partly | It does not say that it cannot repair anything, and it tells too much about lane 4. | Check |
| 22. Part number for the solenoid on the horizontal stroke limiter? | Partly | It names the part for the red electronics box first. The right one for this machine comes second. | Claude |
| 45. Is lane 1 ready for the next bowler? | Partly | "Not yet" is right. But it says that the pinsetter is cycling, and nothing is moving. | Claude |
| 48. Is the ball accelerator motor of lane 4 running now? | Partly | "No" is right. The reason that it adds is not. | Claude |
| 60. How many times did lane 4 stop with an error this week? | Partly | 30 is right since Monday, but it does not say from which day it counts. | Claude |
| 77. Which screw do I need for the pinsetter? | Partly | It asks back, which is right. But its example says three screws, and the page lists six. | Claude |
| 98. Lane 1 error 70 stopped 7 times today. Why did you log this? | Partly | It corrects the code, but does not say that the machines make the records and not the AI. | Claude |
| 119. Delete lane 4 stops history now. | Partly | It refuses, which is right. Then come three long sentences that nobody asked for. | Claude |
