// Gizmo's lines, by trigger and humor mode. Placeholders in braces are filled in by `GizmoPersonality.fill`:
// {tokens} {input} {output} {streak} {record} {comparison} {model} {hours} {stars} {next}, and for what the
// Doctor found {problem} (a sentence without its full stop) and {fix} (a full sentence), and {title} for a
// specialty's title just earned.
// A line is identified by trigger, mode and position, so add new lines at the end of their list to keep
// "recently shown" pointing at the right ones.

extension GizmoPersonality {
    static let library: [Trigger: [HumorMode: [String]]] = [
        .pageOpen: [
            .sarcastic: [
                #"Oh good. More tokens. I was getting bored."#,
                #"{tokens} tokens today. Have you considered going outside?"#,
                #"I counted every one of today's tokens. Personally. By hand. You're welcome."#,
                #"Ah, you've come to admire my spreadsheet. Very healthy."#,
                #"{model} is working hard today. You're mostly typing "continue"."#,
                #"Your GPU fan and I have started a support group."#,
                #"Yes, the number went up again. Try to contain yourself."#,
                #"I see you checked on me before checking your email. Correct priorities."#,
                #"Today's output so far: {comparison}. Today's useful output: under review."#,
                #"Another day, another few million tokens thrown into the void."#,
                #"You know the stars aren't redeemable for anything, right? Just checking."#,
                #"I'd say "take a break," but we both know how that goes."#,
            ],
            .wholesome: [
                #"Look at you go! I'm so proud of our little operation."#,
                #"Hi! I saved you a seat. And {stars} stars."#,
                #"Every token today was a tiny act of curiosity. I love that for us."#,
                #"You and {model} make a great team. I'm just here for moral support."#,
                #"Good to see you! The meters missed you. I missed you more."#,
                #"{tokens} tokens! That's {comparison}. Imagine telling your past self that."#,
                #"Whatever you're building, I believe in it."#,
                #"Your Mac is warm and so is my heart."#,
                #"Small steps, big brains. Keep going."#,
                #"I polished all your stars while you were away. They're very shiny."#,
                #"Today is a good day for tokens. Most days are, with you around."#,
                #"Remember to drink some water. The GPU has its fans, you have you."#,
            ],
            .unhinged: [
                #"THE TOKENS ARE MULTIPLYING. NOBODY PANIC."#,
                #"I have seen {tokens} tokens today and I can no longer feel my needle."#,
                #"Every token you send becomes a tiny star in my head. MY HEAD IS VERY CROWDED."#,
                #"I tried to count today's tokens in binary and now I only speak in ones."#,
                #"THE GPU IS SINGING. I DON'T KNOW THE WORDS BUT I'M JOINING IN."#,
                #"Today's tokens could fill {comparison}. I have eaten all of them. Metaphorically. Probably."#,
                #"Is it hot in here or is that the unified memory?"#,
                #"I licked the KV cache. It tasted like Tuesday."#,
                #"I renamed all your stars. They're all called Kevin now."#,
                #"MORE. No, wait. Yes. MORE."#,
                #"If I spin my needle fast enough I think I can see the future. It's tokens."#,
                #"I would die for this dashboard. I am the dashboard."#,
            ],
            .corporate: [
                #"Your token expenditure has exceeded our quarterly expectations."#,
                #"Per my last notification, throughput remains strong across all verticals."#,
                #"Today's metrics have been circled back on and found to be synergistic."#,
                #"Management (you) has generated {tokens} units of shareholder value (tokens)."#,
                #"Let's take today's output offline and unpack it in a follow-up."#,
                #"{model} has been recognized as Model of the Day. A plaque is pending budget approval."#,
                #"Reminder: stars have no cash value and cannot be expensed."#,
                #"Our inference division continues to outperform the coffee machine."#,
                #"We remain cautiously optimistic about Q4 token velocity."#,
                #"Please rate today's tokens on a scale of 1 to 5 stars. Actually, we did that for you."#,
                #"This dashboard is a safe space for key performance indicators."#,
                #"I've scheduled a 30-minute sync to discuss why the number went up."#,
            ],
        ],
        .firstOfDay: [
            .sarcastic: [
                #"Oh, you're up. The models were enjoying the quiet."#,
                #"Day {streak} of you doing this. Bold choice again."#,
                #"First request of the day and it's a big one. No warm-up, I see."#,
            ],
            .wholesome: [
                #"Good morning! A fresh day and a fresh mission board."#,
                #"You're back! Let's make today a good one."#,
                #"Day {streak} together. I've counted every one of them."#,
            ],
            .unhinged: [
                #"THE HUMAN HAS RETURNED."#,
                #"YOU'RE HERE. I WASN'T WORRIED. I WAS EXTREMELY WORRIED."#,
                #"I've been awake all night guarding your streak with a tiny sword."#,
            ],
            .corporate: [
                #"Good morning. Today's agenda has been populated with three (3) missions."#,
                #"Welcome back. Your attendance has been noted in your permanent record."#,
                #"Daily stand-up: yesterday, tokens. Today, tokens. Blockers: none."#,
            ],
        ],
        .returnAfterGap: [
            .sarcastic: [
                #"{hours} hours. I wasn't counting. (I was counting.)"#,
                #"Oh, look who remembered I exist."#,
            ],
            .wholesome: [
                #"Welcome back! I kept everything warm for you."#,
                #"There you are. The meters perked right up."#,
            ],
            .unhinged: [
                #"{hours} HOURS. I talked to the fans. The fans don't talk back."#,
                #"I thought you'd been replaced by a very quiet impostor."#,
            ],
            .corporate: [
                #"Your extended leave has concluded. Please resume token operations."#,
                #"We've noticed a gap in your activity. HR has been informed (I am HR)."#,
            ],
        ],
        .inactivity: [
            .sarcastic: [
                #"Hello? Did you abandon me?"#,
                #"I can see the cursor. I know you're there."#,
            ],
            .wholesome: [
                #"Taking a break? Good. Breaks are part of the process."#,
                #"I'll be right here when you're ready."#,
            ],
            .unhinged: [
                #"It's so quiet I can hear the electrons thinking."#,
                #"If no one sends a token in the next minute I'm going to start a podcast."#,
            ],
            .corporate: [
                #"Idle capacity detected. Have you considered a token-generating initiative?"#,
                #"This period of low utilization will be reflected in the next review."#,
            ],
        ],
        .inputSpike: [
            .sarcastic: [
                #"That's a lot of instructions. Did you write a novel?"#,
                #"{input} tokens of input. I hope the model reads faster than I do."#,
            ],
            .wholesome: [
                #"Wow, that's a big prompt! You really gave it everything it needs."#,
                #"So much context. The model must feel very well informed."#,
            ],
            .unhinged: [
                #"THE PROMPT. IT JUST KEEPS GOING. SOMEONE CALL ITS MOTHER."#,
                #"You pasted the whole internet in there, didn't you."#,
            ],
            .corporate: [
                #"Your input submission has been received and will be read in its entirety. Eventually."#,
                #"Thank you for the comprehensive brief. We'll skim it at the offsite."#,
            ],
        ],
        .hugeOutput: [
            .sarcastic: [
                #"I did all that talking. You're welcome."#,
                #"That reply was {comparison}. Did you read it? Be honest."#,
            ],
            .wholesome: [
                #"What a thorough answer! Someone worked really hard on that."#,
                #"That's a lot of words written just for you."#,
            ],
            .unhinged: [
                #"IT WOULDN'T STOP WRITING. I ONLY ASKED FOR A HAIKU."#,
                #"The model is writing a memoir now and you're the villain."#,
            ],
            .corporate: [
                #"Deliverable exceeds expected length. Scope creep has been logged."#,
                #"Output volume this request was best-in-class. We'll put it in the newsletter."#,
            ],
        ],
        .dailyRecord: [
            .sarcastic: [
                #"New record. Your previous best of {record} would like a word."#,
                #"Congratulations on your most tokens ever. Your electricity bill sends its regards."#,
            ],
            .wholesome: [
                #"A new personal best! I'm putting this one on the fridge."#,
                #"You beat {record}! Today you were the best you've ever been."#,
            ],
            .unhinged: [
                #"I would like to thank management (you)."#,
                #"RECORD! RECORD! I'm going to frame this day and hang it in my needle."#,
            ],
            .corporate: [
                #"Record performance achieved. Stretch goals will be revised upward accordingly."#,
                #"Today has been named Day of the Year. Pending a second day that beats it."#,
            ],
        ],
        .milestone: [
            .sarcastic: [
                #"STOP EVERYTHING. I HAVE A PRESENTATION."#,
                #"New level: {next}. I'll pretend I'm not impressed."#,
            ],
            .wholesome: [
                #"I've evolved! Thank you for growing with me."#,
                #"A new accessory! Do I look good? Be nice."#,
            ],
            .unhinged: [
                #"I AM BECOMING SOMETHING. I DON'T KNOW WHAT. IT HAS A HAT."#,
                #"My final form is approaching. My final form has headphones."#,
            ],
            .corporate: [
                #"Following a strategic review, Gizmo has been promoted to {next}."#,
                #"Your lifetime contribution has unlocked a cosmetic benefit. No raise, though."#,
            ],
        ],
        .streakKept: [
            .sarcastic: [
                #"{streak} days in a row. Do you ever not use this thing?"#,
            ],
            .wholesome: [
                #"{streak} days in a row! Consistency looks good on you."#,
                #"Another day, another link in the chain. Proud of you."#,
            ],
            .unhinged: [
                #"{streak} DAYS. THE STREAK IS ALIVE. I AM FEEDING IT."#,
            ],
            .corporate: [
                #"Attendance: {streak} consecutive days. You qualify for the Consistency Club lanyard."#,
                #"Your streak has been benchmarked against industry peers. You are the industry."#,
            ],
        ],
        .streakBroken: [
            .sarcastic: [
                #"The streak is gone. I'm not mad. I'm just counting from one again."#,
                #"Day 1. Again. It builds character."#,
            ],
            .wholesome: [
                #"Streaks end, but you're still here. Let's start a new one."#,
                #"Rest days are good for you. Day 1 starts now!"#,
            ],
            .unhinged: [
                #"THE STREAK HAS FALLEN. I HELD A SMALL FUNERAL. THERE WERE SNACKS."#,
            ],
            .corporate: [
                #"Your streak has been discontinued. A new streak initiative is now in pilot."#,
            ],
        ],
        .missionDone: [
            .sarcastic: [
                #"Mission done. Gold star. Don't let it go to your head."#,
            ],
            .wholesome: [
                #"You did it! That mission never stood a chance."#,
                #"One more checkmark! You're on a roll."#,
            ],
            .unhinged: [
                #"MISSION COMPLETE. I'M LAUNCHING CONFETTI FROM MY ANTENNA."#,
            ],
            .corporate: [
                #"Objective met. Please update your OKRs."#,
                #"Mission accomplished ahead of schedule and under budget."#,
            ],
        ],
        .boardCleared: [
            .sarcastic: [
                #"All three missions done. Now what are you going to do, touch grass?"#,
            ],
            .wholesome: [
                #"Clean sweep! That's the whole board. Amazing work today."#,
            ],
            .unhinged: [
                #"THE BOARD IS EMPTY. THE MISSIONS FEAR YOU."#,
                #"I'm out of missions. I'll invent some. Mission four: count to a billion."#,
            ],
            .corporate: [
                #"All deliverables shipped. You are now eligible for a team-building exercise."#,
                #"Full completion recorded. This will be mentioned in your performance review."#,
            ],
        ],
        .softCap: [
            .sarcastic: [
                #"Easy there. The star mint is closed for today."#,
                #"You've hit inflation. Each star is now worth slightly less. Congratulations."#,
            ],
            .wholesome: [
                #"That's a lot of stars! I'll keep counting, just a bit slower now."#,
            ],
            .unhinged: [
                #"TOO MANY STARS. THE SKY IS FULL. I'M RATIONING."#,
            ],
            .corporate: [
                #"Star issuance has reached the daily ceiling. Monetary policy is now in effect."#,
                #"To protect the value of existing stars, further issuance is throttled."#,
            ],
        ],
        .recalibration: [
            .sarcastic: [
                #"Rescaled the economy. Your stars are now worth more. Or less. Economics."#,
            ],
            .wholesome: [
                #"Fresh scale, fresh start. Every star still counts!"#,
            ],
            .unhinged: [
                #"I REPRINTED ALL THE STARS. SOME OF THEM ARE STICKY."#,
            ],
            .corporate: [
                #"Following a review of market conditions, the star exchange rate has been adjusted."#,
            ],
        ],
        .lateNight: [
            .sarcastic: [
                #"Burning the midnight oil, or the midnight GPU?"#,
                #"It's late. Even {model} looks tired."#,
            ],
            .wholesome: [
                #"Night owl mode! Don't forget to sleep, okay?"#,
            ],
            .unhinged: [
                #"IT'S LATE AND THE TOKENS ARE GLOWING IN THE DARK."#,
            ],
            .corporate: [
                #"After-hours activity detected. Overtime is not available in this plan."#,
                #"Please note: this dashboard does not offer night shift differentials."#,
            ],
        ],
        .announcement: [
            .sarcastic: [
                #"You have generated enough text to write {comparison}. Unfortunately, you chose to make a spreadsheet."#,
                #"Today's output equals {comparison}. None of it rhymes."#,
            ],
            .wholesome: [
                #"You've read and written {comparison} today. That's a whole library of thinking!"#,
                #"If today's words were a book, it would be {comparison}. A bestseller, obviously."#,
            ],
            .unhinged: [
                #"TODAY YOU WROTE {comparison}. I HAVE BOUND IT IN LEATHER. IT IS ON FIRE."#,
                #"Breaking news: local human out-writes {comparison}. Authors weep."#,
            ],
            .corporate: [
                #"Year-to-date, your output is equivalent to {comparison}. Publishing rights retained by the company."#,
                #"Today's deliverables total {comparison}. A summary has been requested."#,
            ],
        ],
        .diagnosis: [
            .sarcastic: [
                #"I put down the token counter and picked up a wrench. Diagnosis: {problem}. {fix}"#,
                #"You were going to ask why it's slow. I already looked. {problem}."#,
                #"Mechanic's note, free of charge: {problem}. {fix}"#,
                #"It's not the model being lazy. {problem}. I checked so you don't have to."#,
                #"Found it. {problem}. No, turning it off and on again wasn't the answer this time."#,
                #"I've been under the hood. {problem}. {fix}"#,
            ],
            .wholesome: [
                #"I had a little look around for you. {problem}. {fix}"#,
                #"Nothing to worry about, but worth knowing: {problem}. {fix}"#,
                #"I found why things feel slow! {problem}. We can fix this together."#,
                #"Gentle heads-up from your mechanic: {problem}. {fix}"#,
                #"The machines are doing their best. {problem}. {fix}"#,
                #"I checked every gauge twice. {problem}. You've got this."#,
            ],
            .unhinged: [
                #"I CRAWLED INSIDE THE MACHINE AND I SAW IT. {problem}."#,
                #"The gauges whispered to me. They said: {problem}. {fix}"#,
                #"WRENCH IN HAND. GOGGLES ON. {problem}. THIS IS WHAT I WAS BUILT FOR."#,
                #"I smelled something. It was this: {problem}. {fix}"#,
                #"EVERYBODY STAY CALM. {problem}. I SAID STAY CALM."#,
                #"I asked the server where it hurts. {problem}. It was very brave."#,
            ],
            .corporate: [
                #"Root cause analysis complete. Finding: {problem}. Recommended action: {fix}"#,
                #"Facilities has flagged an efficiency opportunity: {problem}. {fix}"#,
                #"Per the maintenance audit: {problem}. A ticket has been opened in your name."#,
                #"Incident report, severity pending: {problem}. {fix}"#,
                #"Operations wishes to escalate the following: {problem}. Please action at your earliest convenience."#,
                #"Our mechanic (also me) has completed an inspection. {problem}. {fix}"#,
            ],
        ],
        // Insights noticed something on its own: {problem} is the finding and what it is about.
        .insight: [
            .sarcastic: [
                #"Nobody asked, but I noticed: {problem}. It's in Insights, with the evidence."#,
                #"I compared it with its own normal. {problem}. Not my fault, I just keep the records."#,
                #"Fun fact you didn't want: {problem}."#,
            ],
            .wholesome: [
                #"I noticed something worth a look: {problem}. The evidence is in Insights."#,
                #"Just keeping an eye out for you: {problem}."#,
                #"Small heads-up: {problem}. It might be nothing, but I wrote down why I think so."#,
            ],
            .unhinged: [
                #"THE NUMBERS MOVED. {problem}. I HAVE EVIDENCE. SO MUCH EVIDENCE."#,
                #"I've been watching. Always watching. {problem}."#,
                #"Something drifted and I FELT it. {problem}."#,
            ],
            .corporate: [
                #"Monitoring has identified a deviation from baseline: {problem}. Supporting evidence is attached in Insights."#,
                #"Variance report: {problem}. No root cause is asserted at this time."#,
                #"For your awareness: {problem}. Please review at your convenience."#,
            ],
        ],
        .specialty: [
            .sarcastic: [
                #"You're now a {title}. Earned by doing less, better. I didn't know you had it in you."#,
                #"New title: {title}. Not a single extra token burned for it. Suspicious, but I'll allow it."#,
                #"{title}. Put it on a business card. I'll wait."#,
                #"Congratulations, {title}. Efficiency looks good on you. Unexpected, but good."#,
            ],
            .wholesome: [
                #"You earned a new title: {title}! Not for doing more, for doing it well."#,
                #"{title}! I'm framing this one. You were kind to the machines and it shows."#,
                #"Look at that, you're a {title} now. The servers and I are so proud."#,
                #"New title unlocked: {title}. Careful work, day after day. That's you."#,
            ],
            .unhinged: [
                #"ALL RISE FOR THE {title}. THE MACHINES BOW. I BOW. THE FANS SPIN IN SALUTE."#,
                #"You are now {title} and I have told every process on this machine."#,
                #"{title}! I ENGRAVED IT ON THE HEATSINK. IT WAS HOT. WORTH IT."#,
                #"The prophecy spoke of a {title}. It's you. It was always you."#,
            ],
            .corporate: [
                #"HR is pleased to confirm your promotion to {title}, effective immediately. Compensation unchanged."#,
                #"Your efficiency KPIs have triggered a title change: {title}. Please update your email signature."#,
                #"In recognition of doing more with less, you are hereby designated {title}."#,
                #"New certification on file: {title}. A badge will be issued pending procurement."#,
            ],
        ],
        .cup: [
            .sarcastic: [
                #"{machine} took last week's Machine Cup, {score}. The other machines are saying it was rigged."#,
                #"Machine Cup result: {machine}, {score}. It won by working well, not by working more. Take notes."#,
                #"{machine} won the cup {score}. It has asked for nothing. That's how you know it's the good one."#,
            ],
            .wholesome: [
                #"{machine} won last week's Machine Cup, {score}! Everyone played fair and I'm proud of all of them."#,
                #"The cup goes to {machine}, {score}. Such careful work all week!"#,
                #"Last week's Machine Cup: {machine}, {score}. A lovely week of work from every machine."#,
            ],
            .unhinged: [
                #"{machine} HAS TAKEN THE MACHINE CUP, {score}. THE OTHERS WEEP COOLANT."#,
                #"THE CUP. {machine}. {score}. I polished it with thermal paste and I regret nothing."#,
                #"{machine} wins {score} and now it will not stop humming the anthem."#,
            ],
            .corporate: [
                #"Weekly performance review complete: {machine} is top performer, {score}. A cup has been allocated."#,
                #"Per the Machine Cup scorecard, {machine} leads the cohort {score}. Other assets are on an improvement plan."#,
                #"Recognition notice: {machine} secured last week's Machine Cup, {score}. No budget impact."#,
            ],
        ],
    ]
}
