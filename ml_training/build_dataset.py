"""Build stratified train / val / held-out test datasets for Attention Lens.

Data sources:
  1. Public Google Play Store dataset (krishnaik06/playstore-Dataset, GPL-3.0)
  2. Public F-Droid open-source Android app index (f-droid.org/repo/index-v1.json)
  3. Seed package-prefix & keyword rules extracted from AutoCategorizationService
  4. Train-only synthetic augmentation (package-segment variants, casing/noise,
     popular Indian & productivity apps)
  5. Independent hand-labeled held-out test set (non-overlapping with train/val)

Outputs:
  ml_training/data/train.csv
  ml_training/data/val.csv
  ml_training/data/test_heldout.csv
  ml_training/results/dataset_summary.json
"""

from __future__ import annotations

import json
import random
import re
from collections import Counter
from pathlib import Path

import pandas as pd
import requests
from sklearn.model_selection import train_test_split

from common import (
    CATEGORY_LABELS,
    DATA_DIR,
    RAW_DATA_DIR,
    RESULTS_DIR,
    ensure_dirs,
    format_model_input,
    normalize_name,
    normalize_package,
)

SEED = 42

PLAYSTORE_URL = (
    "https://raw.githubusercontent.com/krishnaik06/playstore-Dataset/main/googleplaystore.csv"
)
FDROID_URL = "https://f-droid.org/repo/index-v1.json"

# ── Explicit Play Store Category → Attention Lens 5-Class Mapping ─────────────
# Ambiguous categories like LIFESTYLE, BEAUTY, ART_AND_DESIGN, NEWS_AND_MAGAZINES,
# and PARENTING are excluded rather than force-mapped to noisy labels.
PLAYSTORE_CATEGORY_MAP: dict[str, str] = {
    "PRODUCTIVITY": "deep_work",
    "BUSINESS": "deep_work",
    "SOCIAL": "social",
    "COMMUNICATION": "social",      # Ambiguity note: includes messaging + some browsers
    "DATING": "social",
    "EDUCATION": "learning",
    "BOOKS_AND_REFERENCE": "learning",
    "GAME": "entertainment",
    "ENTERTAINMENT": "entertainment",
    "VIDEO_PLAYERS": "entertainment",
    "COMICS": "entertainment",
    "SPORTS": "entertainment",
    "PHOTOGRAPHY": "entertainment",
    "TOOLS": "utility",
    "FINANCE": "utility",
    "MAPS_AND_NAVIGATION": "utility",
    "WEATHER": "utility",
    "HEALTH_AND_FITNESS": "utility",
    "MEDICAL": "utility",
    "SHOPPING": "utility",
    "TRAVEL_AND_LOCAL": "utility",
    "FOOD_AND_DRINK": "utility",
    "PERSONALIZATION": "utility",
    "AUTO_AND_VEHICLES": "utility",
    "HOUSE_AND_HOME": "utility",
    "LIBRARIES_AND_DEMO": "utility",
}

# Genres used to disambiguate Play Store's FAMILY category
FAMILY_LEARNING_GENRES = {"Education", "Educational"}
FAMILY_ENTERTAINMENT_GENRES = {
    "Action", "Adventure", "Arcade", "Board", "Card", "Casino", "Casual",
    "Entertainment", "Music", "Puzzle", "Racing", "Role Playing",
    "Simulation", "Sports", "Strategy", "Trivia", "Word",
}

# ── Explicit F-Droid Category → Attention Lens 5-Class Mapping ────────────────
FDROID_CATEGORY_MAP: dict[str, str] = {
    # Deep Work
    "Note": "deep_work",
    "Task": "deep_work",
    "Writing": "deep_work",
    "Development": "deep_work",
    "Code & Forge": "deep_work",
    "Schedule": "deep_work",
    "Calendar & Agenda": "deep_work",
    "Time Tracker": "deep_work",
    "Habit Tracker": "deep_work",
    "Text Editor": "deep_work",
    # Social
    "Messaging": "social",
    "Social Network": "social",
    "Voice & Video Chat": "social",
    "Forum": "social",
    "Phone & SMS": "social",
    # Learning
    "Science & Education": "learning",
    "Reading": "learning",
    "Ebook Reader": "learning",
    "Translation & Dictionary": "learning",
    "Educational Game": "learning",
    "Music Practice Tool": "learning",
    # Entertainment
    "Multimedia": "entertainment",
    "Puzzle Game": "entertainment",
    "Casual Game": "entertainment",
    "Action Game": "entertainment",
    "Strategy Game": "entertainment",
    "Board Game": "entertainment",
    "Card Game": "entertainment",
    "Role-Playing Game": "entertainment",
    "Word Game": "entertainment",
    "Party Game": "entertainment",
    "Shooter Game": "entertainment",
    "Sport Game": "entertainment",
    "Platformer Game": "entertainment",
    "Visual Novel": "entertainment",
    "Online Media Player": "entertainment",
    "Local Media Player": "entertainment",
    "Podcast": "entertainment",
    "Radio": "entertainment",
    "Audiobook": "entertainment",
    "Emulator": "entertainment",
    "Dice": "entertainment",
    "Lyrics": "entertainment",
    # Utility
    "System": "utility",
    "Connectivity": "utility",
    "Security": "utility",
    "Navigation": "utility",
    "Finance Manager": "utility",
    "Password & 2FA": "utility",
    "VPN & Proxy": "utility",
    "Calculator": "utility",
    "Weather": "utility",
    "Browser": "utility",
    "Email": "utility",
    "File Manager": "utility",
    "File Transfer": "utility",
    "Cloud Storage & File Sync": "utility",
    "Clock": "utility",
    "Alarm Clock": "utility",
    "Stopwatch": "utility",
    "Flashlight": "utility",
    "Unit Convertor": "utility",
    "Wallet": "utility",
    "Pass Wallet": "utility",
    "OCR": "utility",
    "Launcher": "utility",
    "App Manager": "utility",
    "Battery": "utility",
    "Network Analyzer": "utility",
    "Camera": "utility",
    "Recorder": "utility",
}

# ── Seed rules mirrored from lib/services/auto_categorization_service.dart ───
# Kept as training seeds (never placed in test_heldout.csv).
DART_KEYWORD_SEEDS: list[tuple[str, str, str]] = [
    # Entertainment
    ("Game Play", "com.example.game", "entertainment"),
    ("Video Movie Stream", "com.example.video.stream", "entertainment"),
    ("Music Podcast Radio TV", "com.example.music.radio", "entertainment"),
    # Social
    ("Chat Message Social", "com.example.chat.social", "social"),
    ("Meet Talk Call Friend Community", "com.example.community", "social"),
    # Learning
    ("Learn Course Study Tutor", "com.example.learn.study", "learning"),
    ("Quiz Lesson Skill Edu School", "com.example.edu.school", "learning"),
    # Deep Work
    ("Note Task Todo Work", "com.example.note.task", "deep_work"),
    ("Code Write Plan Focus Project Office", "com.example.focus.project", "deep_work"),
    # Utility
    ("Bank Pay Wallet Finance", "com.example.bank.pay", "utility"),
    ("Map Mail Email File Scan Camera", "com.example.mail.file", "utility"),
    ("Clock Alarm Weather Calculator", "com.example.clock.weather", "utility"),
]

DART_PACKAGE_SEEDS: list[tuple[str, str, str]] = [
    # Social
    ("Instagram", "com.instagram.android", "social"),
    ("Facebook", "com.facebook.katana", "social"),
    ("X Twitter", "com.twitter.android", "social"),
    ("Snapchat", "com.snapchat.android", "social"),
    ("TikTok", "com.zhiliaoapp.musically", "social"),
    ("TikTok", "com.ss.android.ugc.trill", "social"),
    ("WhatsApp", "com.whatsapp", "social"),
    ("LinkedIn", "com.linkedin.android", "social"),
    ("BeReal", "com.bereal.ft", "social"),
    ("Discord", "com.discord", "social"),
    ("Tumblr", "com.tumblr", "social"),
    ("Pinterest", "com.pinterest", "social"),
    ("Telegram", "com.telegram.messenger", "social"),
    ("Telegram", "org.telegram.messenger", "social"),
    # Entertainment
    ("Reddit", "com.reddit.frontpage", "entertainment"),
    ("YouTube", "com.google.android.youtube", "entertainment"),
    ("Netflix", "com.netflix.mediaclient", "entertainment"),
    ("Spotify", "com.spotify.music", "entertainment"),
    ("Prime Video", "com.amazon.avod.thirdpartyclient", "entertainment"),
    ("Hotstar", "com.hotstar.android", "entertainment"),
    ("JioCinema", "com.jio.media.jiocinema", "entertainment"),
    ("MX Player", "com.mxtech.videoplayer.ad", "entertainment"),
    ("Bilibili", "com.zhiliao.bilibili", "entertainment"),
    ("Twitch", "tv.twitch.android.app", "entertainment"),
    ("SoundCloud", "com.soundcloud.android", "entertainment"),
    ("Apple Music", "com.apple.android.music", "entertainment"),
    ("Amazon Music", "com.amazon.mp3", "entertainment"),
    # Learning
    ("Duolingo", "com.duolingo", "learning"),
    ("Coursera", "com.coursera.android", "learning"),
    ("Udemy", "com.udemy.android", "learning"),
    ("Khan Academy", "org.khanacademy.android", "learning"),
    ("Quizlet", "com.quizlet.quizletandroid", "learning"),
    ("Memrise", "com.memrise.android.memrisecompanion", "learning"),
    ("Babbel", "com.babbel.mobile.android.en", "learning"),
    ("Google Classroom", "com.google.android.apps.classroom", "learning"),
    ("Linguee", "de.linguee.linguee", "learning"),
    # Deep Work
    ("Notion", "notion.id", "deep_work"),
    ("Notion", "com.notion.android", "deep_work"),
    ("Microsoft Office", "com.microsoft.office.officehubrow", "deep_work"),
    ("Microsoft Teams", "com.microsoft.teams", "deep_work"),
    ("Microsoft To Do", "com.microsoft.todos", "deep_work"),
    ("Google Docs", "com.google.android.apps.docs", "deep_work"),
    ("Google Sheets", "com.google.android.apps.sheets", "deep_work"),
    ("Google Slides", "com.google.android.apps.slides", "deep_work"),
    ("Todoist", "com.todoist", "deep_work"),
    ("Any.do", "com.anydo", "deep_work"),
    ("Obsidian", "com.obsidianmd.obsidian", "deep_work"),
    ("Evernote", "com.evernote", "deep_work"),
    ("Roam Research", "com.roamresearch.app", "deep_work"),
    ("Slack", "com.slack", "deep_work"),
    # Utility
    ("Gmail", "com.google.android.gm", "utility"),
    ("Google Maps", "com.google.android.apps.maps", "utility"),
    ("Google Calendar", "com.google.android.calendar", "utility"),
    ("Google Keep", "com.google.android.keep", "utility"),
    ("Contacts", "com.google.android.contacts", "utility"),
    ("Settings", "com.android.settings", "utility"),
    ("Samsung Settings", "com.samsung.android.settings", "utility"),
    ("MIUI System", "com.miui.securitycenter", "utility"),
    ("OnePlus Utility", "com.oneplus.deskclock", "utility"),
    ("PayPal", "com.paypal.android.p2pmobile", "utility"),
    ("Paytm", "net.one97.paytm", "utility"),
    ("PhonePe", "com.phonepe.app", "utility"),
    ("Google Pay", "com.gpay.android", "utility"),
    ("Messages", "com.google.android.apps.messaging", "utility"),
    ("Samsung Messages", "com.samsung.android.messaging", "utility"),
    ("Chrome", "com.android.chrome", "utility"),
    ("Firefox", "org.mozilla.firefox", "utility"),
    ("Phone", "com.google.android.dialer", "utility"),
    ("Samsung Phone", "com.samsung.android.dialer", "utility"),
]

# Train-only India & domain-rich popular apps (distinct from held-out test set)
TRAIN_DOMAIN_APPS: list[tuple[str, str, str]] = [
    # Deep Work
    ("Trello", "com.trello", "deep_work"),
    ("Asana", "com.asana.app", "deep_work"),
    ("Linear", "com.linear.app", "deep_work"),
    ("Jira", "com.atlassian.android.jira.core", "deep_work"),
    ("Confluence", "com.atlassian.android.confluence.core", "deep_work"),
    ("ClickUp", "co.mangotechnologies.clickup", "deep_work"),
    ("Monday.com", "com.monday.monday", "deep_work"),
    ("TickTick", "com.ticktick.task", "deep_work"),
    ("Forest Focus", "cc.forestapp", "deep_work"),
    ("Focus To-Do", "com.superelement.pomodoro", "deep_work"),
    ("Zoho Projects", "com.zoho.projects", "deep_work"),
    ("Zoho Mail", "com.zoho.mail", "deep_work"),
    ("Zoom Workplace", "us.zoom.videomeetings", "deep_work"),
    ("Google Drive", "com.google.android.apps.docs.editors.docs", "deep_work"),
    ("Dropbox", "com.dropbox.android", "deep_work"),
    ("GitHub", "com.github.android", "deep_work"),
    ("Termux", "com.termux", "deep_work"),
    ("Figma", "com.figma.mirror", "deep_work"),
    ("Canva", "com.canva.editor", "deep_work"),
    ("Overleaf", "com.overleaf.app", "deep_work"),
    # Social
    ("Threads", "com.instagram.barcelona", "social"),
    ("Signal", "org.thoughtcrime.securesms", "social"),
    ("ShareChat", "in.mohalla.sharechat", "social"),
    ("Koo", "com.koo.app", "social"),
    ("Bumble", "com.bumble.app", "social"),
    ("Tinder", "com.tinder", "social"),
    ("Hinge", "co.hinge.app", "social"),
    ("Facebook Messenger", "com.facebook.orca", "social"),
    ("WhatsApp Business", "com.whatsapp.w4b", "social"),
    ("WeChat", "com.tencent.mm", "social"),
    ("Line", "jp.naver.line.android", "social"),
    ("Viber", "com.viber.voip", "social"),
    ("Bluesky", "xyz.blueskyweb.app", "social"),
    ("Clubhouse", "com.clubhouse.app", "social"),
    ("Meetup", "com.meetup", "social"),
    # Learning
    ("Unacademy", "com.unacademyapp", "learning"),
    ("BYJU'S", "com.byjus.thelearningapp", "learning"),
    ("Physics Wallah", "xyz.penpencil.physicswala", "learning"),
    ("Vedantu", "com.vedantu.app", "learning"),
    ("Toppr", "haygot.togyah.app", "learning"),
    ("edX", "org.edx.mobile", "learning"),
    ("Brilliant", "org.brilliant.android", "learning"),
    ("AnkiDroid", "com.ichi2.anki", "learning"),
    ("SoloLearn", "com.sololearn", "learning"),
    ("Mimo", "com.getmimo", "learning"),
    ("Busuu", "com.busuu.android.enc", "learning"),
    ("Drops", "com.languagedrops.drops.international", "learning"),
    ("Photomath", "com.microblink.photomath", "learning"),
    ("Brainly", "co.brainly", "learning"),
    ("Wikipedia", "org.wikipedia", "learning"),
    ("Kindle", "com.amazon.kindle", "learning"),
    ("Audible", "com.audible.application", "learning"),
    ("Codecademy Go", "com.ryzac.codecademygo", "learning"),
    # Entertainment
    ("SonyLIV", "com.sonyliv", "entertainment"),
    ("ZEE5", "com.graymatrix.did", "entertainment"),
    ("JioSaavn", "com.jio.media.jiobeats", "entertainment"),
    ("Gaana", "com.gaana", "entertainment"),
    ("Wynk Music", "com.bsbportal.music", "entertainment"),
    ("YouTube Music", "com.google.android.apps.youtube.music", "entertainment"),
    ("Moj", "in.mohalla.video", "entertainment"),
    ("Josh", "com.eterno.shortvideos", "entertainment"),
    ("Crunchyroll", "com.crunchyroll.crunchyroid", "entertainment"),
    ("VLC", "org.videolan.vlc", "entertainment"),
    ("Steam", "com.valvesoftware.android.steam.community", "entertainment"),
    ("BGMI", "com.pubg.imobile", "entertainment"),
    ("Clash of Clans", "com.supercell.clashofclans", "entertainment"),
    ("Candy Crush Saga", "com.king.candycrushsaga", "entertainment"),
    ("Ludo King", "com.ludo.king", "entertainment"),
    ("9GAG", "com.ninegag.android.app", "entertainment"),
    ("IMDb", "com.imdb.mobile", "entertainment"),
    # Utility
    ("BHIM UPI", "in.org.npci.upiapp", "utility"),
    ("CRED", "com.dreamplug.androidapp", "utility"),
    ("Zerodha Kite", "com.zerodha.kite3", "utility"),
    ("Groww", "com.nextbillion.groww", "utility"),
    ("Swiggy", "in.swiggy.android", "utility"),
    ("Zomato", "com.application.zomato", "utility"),
    ("Blinkit", "com.grofers.customerapp", "utility"),
    ("Zepto", "com.zeptoconsumerapp", "utility"),
    ("Flipkart", "com.flipkart.android", "utility"),
    ("Amazon Shopping", "in.amazon.mShop.android.shopping", "utility"),
    ("Uber", "com.ubercab", "utility"),
    ("Ola", "com.olacabs.customer", "utility"),
    ("Rapido", "com.rapido.passenger", "utility"),
    ("IRCTC Rail Connect", "cris.org.in.prs.ima", "utility"),
    ("DigiLocker", "com.digilocker.android", "utility"),
    ("mAadhaar", "in.gov.uidai.mAadhaarPlus", "utility"),
    ("Google Authenticator", "com.google.android.apps.authenticator2", "utility"),
    ("Bitwarden", "com.x8bit.bitwarden", "utility"),
    ("CamScanner", "com.intsig.camscanner", "utility"),
    ("Adobe Scan", "com.adobe.scan.android", "utility"),
    ("Google Files", "com.google.android.apps.nbu.files", "utility"),
    ("Brave Browser", "com.brave.browser", "utility"),
]

# ── Hand-labeled Held-Out Test Set (200 real apps, 40 per class) ──────────────
# Intentionally diverse: unseen productivity, social, learning, entertainment,
# and utility apps (including Indian/regional & long-tail apps) with ZERO overlap
# against train/val and avoiding simple prefix-table trivialities where possible.
HELD_OUT_TEST_SET: list[tuple[str, str, str]] = [
    # ── deep_work (40) ──
    ("Airtable", "com.airtable.airtable", "deep_work"),
    ("Coda", "io.coda.android", "deep_work"),
    ("Bear Notes", "net.shinyfrog.bear", "deep_work"),
    ("Workflowy", "com.workflowy.android", "deep_work"),
    ("Craft Docs", "com.lukilabs.craft", "deep_work"),
    ("Logseq", "com.logseq.app", "deep_work"),
    ("Joplin", "net.cozic.joplin", "deep_work"),
    ("Standard Notes", "com.standardnotes", "deep_work"),
    ("Basecamp", "com.basecamp.bc3", "deep_work"),
    ("Wrike", "com.wrike", "deep_work"),
    ("Smartsheet", "com.smartsheet.android", "deep_work"),
    ("Miro", "com.realtimeboard.miro", "deep_work"),
    ("Mural", "co.mural.android", "deep_work"),
    ("Microsoft OneNote", "com.microsoft.office.onenote", "deep_work"),
    ("Microsoft Planner", "com.microsoft.planner", "deep_work"),
    ("Google Tasks", "com.google.android.apps.tasks", "deep_work"),
    ("Pomodone", "com.pomodoneapp", "deep_work"),
    ("Toggl Track", "com.toggl.giskard", "deep_work"),
    ("Clockify", "me.clockify.android", "deep_work"),
    ("Harvest Time Tracker", "com.harvestapp", "deep_work"),
    ("Habitica", "com.habitrpg.android.habitica", "deep_work"),
    ("Loop Habit Tracker", "org.isoron.uhabits", "deep_work"),
    ("Mattermost", "com.mattermost.rn", "deep_work"),
    ("Rocket Chat", "chat.rocket.android", "deep_work"),
    ("Zoho Workplace", "com.zoho.workplace", "deep_work"),
    ("Freshdesk", "com.freshdesk.helpdesk", "deep_work"),
    ("Zendesk Support", "com.zendesk.android", "deep_work"),
    ("GitLab", "com.gitlab.android", "deep_work"),
    ("Bitbucket", "com.atlassian.bitbucket", "deep_work"),
    ("VS Code Mobile", "com.vscode.editor", "deep_work"),
    ("Acode Code Editor", "com.foxdebug.acodefree", "deep_work"),
    ("DroidEdit", "com.aor.droidedit", "deep_work"),
    ("iA Writer", "net.ia.iawriter", "deep_work"),
    ("Ulysses Writing", "com.ulyssesapp.android", "deep_work"),
    ("Scrivener", "com.literatureandlatte.scrivener", "deep_work"),
    ("Grammarly Keyboard", "com.grammarly.android.keyboard", "deep_work"),
    ("DeepL Write", "com.deepl.write", "deep_work"),
    ("XMind Mind Mapping", "net.xmind.doughnut", "deep_work"),
    ("SimpleMind", "com.modelmakertools.simplemindpro", "deep_work"),
    ("Loom Screen Recorder", "com.loom.android", "deep_work"),

    # ── social (40) ──
    ("Mastodon", "org.joinmastodon.android", "social"),
    ("Element Matrix", "im.vector.app", "social"),
    ("Session Private Messenger", "network.loki.messenger", "social"),
    ("Briar", "org.briarproject.briar.android", "social"),
    ("GroupMe", "com.groupme.android", "social"),
    ("KakaoTalk", "com.kakao.talk", "social"),
    ("Zalo", "com.zing.zalo", "social"),
    ("Vero", "co.vero.app", "social"),
    ("Nextdoor", "com.nextdoor", "social"),
    ("Fishbowl", "com.fishbowlapp", "social"),
    ("Blind Workplace Chat", "com.teamblind.blind", "social"),
    ("Marco Polo", "co.happybits.marcopolo", "social"),
    ("Locket Widget", "com.locket.Locket", "social"),
    ("Tandem", "net.tandem", "social"),
    ("HelloTalk", "com.hellotalk", "social"),
    ("OkCupid", "com.okcupid.okcupid", "social"),
    ("Coffee Meets Bagel", "com.coffeemeetsbagel", "social"),
    ("Happn", "com.ftw_and_co.happn", "social"),
    ("Aisle Dating", "com.aisle.app", "social"),
    ("Jeevansathi", "com.jeevansathi.android", "social"),
    ("Shaadi.com", "com.shaadi.android", "social"),
    ("Skype", "com.skype.raider", "social"),
    ("Google Chat", "com.google.android.apps.dynamite", "social"),
    ("Guilded", "gg.guilded", "social"),
    ("Amino Communities", "com.narvii.amino.master", "social"),
    ("MeWe", "com.mewe", "social"),
    ("Tumile", "com.tumile.videochat", "social"),
    ("Azar Video Chat", "com.azarlive.android", "social"),
    ("Yubo", "co.yellw.yellowapp", "social"),
    ("Wink", "com.nine.wink", "social"),
    ("Slowly Pen Pal", "com.slowlyapp", "social"),
    ("Bottled", "com.bottledapp.bottled", "social"),
    ("Nostr Amethyst", "com.vitorpamplona.amethyst", "social"),
    ("Zulip", "com.zulipmobile", "social"),
    ("Chime", "com.amazon.chime", "social"),
    ("Threema", "ch.threema.app", "social"),
    ("Wire", "com.wire", "social"),
    ("Wickr Me", "com.mywickr.wickr2", "social"),
    ("Beeper", "com.beeper.chat", "social"),
    ("Texts", "com.texts.android", "social"),

    # ── learning (40) ──
    ("Skillshare", "com.skillshare.Skillshare", "learning"),
    ("MasterClass", "com.yanka.mc", "learning"),
    ("Pluralsight", "com.pluralsight", "learning"),
    ("DataCamp", "com.datacamp", "learning"),
    ("Udacity", "com.udacity.android", "learning"),
    ("FutureLearn", "com.futurelearn.android", "learning"),
    ("Alison Courses", "com.alison.mobile", "learning"),
    ("NPTEL", "in.ac.iitm.nptel", "learning"),
    ("SWAYAM", "in.gov.swayam.app", "learning"),
    ("DIKSHA", "in.gov.diksha.app", "learning"),
    ("DoubtNut", "com.doubtnutapp", "learning"),
    ("Gradeup Exam Prep", "co.gradeup.android", "learning"),
    ("Testbook", "com.testbook.tbapp", "learning"),
    ("Adda247", "com.adda247.app", "learning"),
    ("Busuu Spanish", "com.busuu.android.es", "learning"),
    ("Rosetta Stone", "air.com.rosettastone.mobile.CoursePlayer", "learning"),
    ("italki", "com.italki.app", "learning"),
    ("Clozemaster", "com.clozemaster.v2", "learning"),
    ("Elevate Brain Training", "com.elevateapp.elevate", "learning"),
    ("Lumosity", "com.lumoslabs.lumosity", "learning"),
    ("Peak Brain Games", "com.brainbow.peak.app", "learning"),
    ("Yousician", "com.yousician.yousician", "learning"),
    ("Simply Piano", "com.joytunes.simplypiano", "learning"),
    ("Fender Play", "com.fender.play", "learning"),
    ("Mimo Python", "com.mimo.python", "learning"),
    ("Enki Coding", "com.enki.insights", "learning"),
    ("Programming Hub", "com.freeit.java", "learning"),
    ("GeeksforGeeks", "free.programming.programming", "learning"),
    ("LeetCode", "com.leetcode.android", "learning"),
    ("HackerRank", "com.hackerrank.android", "learning"),
    ("WolframAlpha", "com.wolfram.android.alpha", "learning"),
    ("GeoGebra Graphing", "org.geogebra.android", "learning"),
    ("Desmos Graphing", "com.desmos.calculator", "learning"),
    ("Symbolab Math", "com.devsense.symbolab", "learning"),
    ("TED", "com.ted.android", "learning"),
    ("Blinkist", "com.blinkslabs.blinkist.android", "learning"),
    ("Headway Book Summaries", "com.headway.books", "learning"),
    ("Scribd", "com.scribd.app.reader0", "learning"),
    ("Kobo Books", "com.kobobooks.android", "learning"),
    ("Merriam-Webster Dictionary", "com.merriamwebster", "learning"),

    # ── entertainment (40) ──
    ("Vimeo", "com.vimeo.android.videoapp", "entertainment"),
    ("Dailymotion", "com.dailymotion.dailymotion", "entertainment"),
    ("Rumble", "com.rumble.battles", "entertainment"),
    ("Hulu", "com.hulu.plus", "entertainment"),
    ("Max HBO", "com.wbd.stream", "entertainment"),
    ("Peacock TV", "com.peacocktv.peacockandroid", "entertainment"),
    ("Paramount+", "com.cbs.ott", "entertainment"),
    ("MUBI", "com.mubi", "entertainment"),
    ("Plex", "com.plexapp.android", "entertainment"),
    ("Kodi", "org.xbmc.kodi", "entertainment"),
    ("Tubi TV", "com.tubitv", "entertainment"),
    ("Pluto TV", "tv.pluto.android", "entertainment"),
    ("AHA Video", "ahaflix.tv", "entertainment"),
    ("Hoichoi", "com.viewlift.hoichoi", "entertainment"),
    ("Hungama Music", "com.hungama.myplay.activity", "entertainment"),
    ("Deezer", "deezer.android.app", "entertainment"),
    ("Tidal", "com.aspiro.tidal", "entertainment"),
    ("Bandcamp", "com.bandcamp.android", "entertainment"),
    ("Pocket Casts", "au.com.shiftyjelly.pocketcasts", "entertainment"),
    ("AntennaPod", "de.danoeh.antennapod", "entertainment"),
    ("TuneIn Radio", "tunein.player", "entertainment"),
    ("WEBTOON", "com.naver.linewebtoon", "entertainment"),
    ("Manga Plus", "jp.co.shueisha.mangaplus", "entertainment"),
    ("Roblox", "com.roblox.client", "entertainment"),
    ("Minecraft", "com.mojang.minecraftpe", "entertainment"),
    ("Among Us", "com.innersloth.spacemafia", "entertainment"),
    ("Brawl Stars", "com.supercell.brawlstars", "entertainment"),
    ("Clash Royale", "com.supercell.clashroyale", "entertainment"),
    ("Genshin Impact", "com.miHoYo.GenshinImpact", "entertainment"),
    ("Subway Surfers", "com.kiloo.subwaysurf", "entertainment"),
    ("Temple Run 2", "com.imangi.templerun2", "entertainment"),
    ("Free Fire MAX", "com.dts.freefiremax", "entertainment"),
    ("Call of Duty Mobile", "com.activision.callofduty.shooter", "entertainment"),
    ("Chess.com", "com.chess", "entertainment"),
    ("Lichess", "org.lichess.mobileapp", "entertainment"),
    ("Letterboxd", "com.letterboxd.letterboxd", "entertainment"),
    ("BookMyShow", "com.bt.bms", "entertainment"),
    ("FanCode", "com.fancode.android", "entertainment"),
    ("Cricbuzz", "com.cricbuzz.android", "entertainment"),
    ("ESPN", "com.espn.score_center", "entertainment"),

    # ── utility (40) ──
    ("Google Translate", "com.google.android.apps.translate", "utility"),
    ("Google Lens", "com.google.ar.lens", "utility"),
    ("Google Clock", "com.google.android.deskclock", "utility"),
    ("Google Calculator", "com.google.android.calculator", "utility"),
    ("Google Authenticator", "com.google.android.apps.authenticator", "utility"),
    ("1Password", "com.onepassword.android", "utility"),
    ("Dashlane", "com.dashlane", "utility"),
    ("NordVPN", "com.nordvpn.android", "utility"),
    ("ProtonVPN", "ch.protonvpn.android", "utility"),
    ("ProtonMail", "ch.protonmail.android", "utility"),
    ("Microsoft Outlook", "com.microsoft.office.outlook", "utility"),
    ("BlueMail", "me.bluemail.mail", "utility"),
    ("DuckDuckGo Browser", "com.duckduckgo.mobile.android", "utility"),
    ("Opera Browser", "com.opera.browser", "utility"),
    ("Waze", "com.waze", "utility"),
    ("Citymapper", "com.citymapper.app.release", "utility"),
    ("Moovit", "com.tranzmate", "utility"),
    ("Chalo Bus", "app.zophop", "utility"),
    ("RedBus", "in.redbus.android", "utility"),
    ("MakeMyTrip", "com.makemytrip", "utility"),
    ("Goibibo", "com.goibibo", "utility"),
    ("Ixigo Trains", "com.ixigo.train.ixitrain", "utility"),
    ("HDFC Bank", "com.snapwork.hdfc", "utility"),
    ("SBI YONO", "com.sbi.lotusintouch", "utility"),
    ("ICICI iMobile", "com.csam.icici.bank.imobile", "utility"),
    ("Axis Mobile", "com.axis.mobile", "utility"),
    ("Splitwise", "com.Splitwise.SplitwiseMobile", "utility"),
    ("Wise", "com.transferwise.android", "utility"),
    ("Revolut", "com.revolut.revolut", "utility"),
    ("BigBasket", "com.bigbasket.mobileapp", "utility"),
    ("Myntra", "com.myntra.android", "utility"),
    ("Ajio", "com.ril.ajio", "utility"),
    ("Meesho", "com.meesho.supply", "utility"),
    ("Nykaa", "com.fsn.nds", "utility"),
    ("AccuWeather", "com.accuweather.android", "utility"),
    ("Windy Weather", "com.windyty.android", "utility"),
    ("Adobe Acrobat Reader", "com.adobe.reader", "utility"),
    ("Microsoft Lens", "com.microsoft.office.officelens", "utility"),
    ("Speedtest Ookla", "org.zwanoo.android.speedtest", "utility"),
    ("Truecaller", "com.truecaller", "utility"),
]


def download_if_missing(url: str, dest: Path) -> None:
    if dest.exists() and dest.stat().st_size > 0:
        return
    print(f"Downloading {url} -> {dest}")
    resp = requests.get(url, timeout=120)
    resp.raise_for_status()
    dest.write_bytes(resp.content)


def load_playstore_rows(csv_path: Path) -> tuple[list[dict], dict]:
    df = pd.read_csv(csv_path)
    df = df.dropna(subset=["App", "Category"]).drop_duplicates(subset=["App"])
    rows: list[dict] = []
    skipped = Counter()

    for _, r in df.iterrows():
        app_name = str(r["App"]).strip()
        cat = str(r["Category"]).strip()
        genres = str(r.get("Genres", "") or "").strip()
        if not app_name or cat == "1.9":
            continue

        target: str | None = None
        if cat in PLAYSTORE_CATEGORY_MAP:
            target = PLAYSTORE_CATEGORY_MAP[cat]
        elif cat == "FAMILY":
            genre_parts = {g.strip() for g in genres.split(";") if g.strip()}
            if genre_parts & FAMILY_LEARNING_GENRES:
                target = "learning"
            elif genre_parts & FAMILY_ENTERTAINMENT_GENRES:
                target = "entertainment"
            else:
                skipped["FAMILY_ambiguous"] += 1
        else:
            skipped[cat] += 1

        if target is not None:
            rows.append({
                "app_name": app_name,
                "package_id": "",
                "label": target,
                "source": f"playstore:{cat}",
            })
    return rows, dict(skipped)


def load_fdroid_rows(json_path: Path) -> tuple[list[dict], dict]:
    data = json.loads(json_path.read_text(encoding="utf-8"))
    apps = data.get("apps", [])
    rows: list[dict] = []
    skipped = Counter()

    for app in apps:
        pkg = (app.get("packageName") or "").strip()
        loc_en = (app.get("localized") or {}).get("en-US") or {}
        name = (app.get("name") or loc_en.get("name") or "").strip()
        cats = app.get("categories") or []
        if not pkg or not name or not cats:
            skipped["missing_fields"] += 1
            continue

        mapped = {FDROID_CATEGORY_MAP[c] for c in cats if c in FDROID_CATEGORY_MAP}
        if len(mapped) == 1:
            target = next(iter(mapped))
            rows.append({
                "app_name": name,
                "package_id": pkg,
                "label": target,
                "source": f"fdroid:{cats[0]}",
            })
        elif len(mapped) > 1:
            skipped["multi_class_conflict"] += 1
        else:
            skipped["unmapped_category"] += 1
    return rows, dict(skipped)


def augment_training_row(row: dict, rng: random.Random) -> list[dict]:
    """Create label/package-segment variants strictly inside the training split."""
    app_name = row["app_name"]
    pkg = row["package_id"]
    label = row["label"]
    variants: list[dict] = []

    # 1. If we have both app_name and package_id, also add app-name-only and
    #    lowercase-pkg variants so the model handles missing/noisy package tokens.
    if pkg:
        variants.append({
            "app_name": app_name,
            "package_id": "",
            "label": label,
            "source": "aug:name_only",
        })
        variants.append({
            "app_name": app_name.lower(),
            "package_id": pkg.lower(),
            "label": label,
            "source": "aug:lowercase",
        })
        # Package-derived synthetic phrasing (e.g. "com.todoist" -> "todoist app")
        parts = [p for p in re.split(r"[\.\-_]+", pkg.lower()) if p and p not in {"com", "org", "net", "io", "in", "android", "app", "apps"}]
        if parts:
            variants.append({
                "app_name": f"{app_name} {' '.join(parts[:2])}",
                "package_id": pkg,
                "label": label,
                "source": "aug:pkg_expand",
            })
    else:
        # Clean punctuation variant for Play Store names without package IDs
        cleaned = re.sub(r"[:\-–—\|&]+", " ", app_name).strip()
        if cleaned and cleaned != app_name:
            variants.append({
                "app_name": cleaned,
                "package_id": "",
                "label": label,
                "source": "aug:clean_punct",
            })
    return variants


def main() -> None:
    rng = random.Random(SEED)
    ensure_dirs([DATA_DIR, RAW_DATA_DIR, RESULTS_DIR])

    playstore_csv = RAW_DATA_DIR / "googleplaystore.csv"
    fdroid_json = RAW_DATA_DIR / "fdroid_index.json"
    download_if_missing(PLAYSTORE_URL, playstore_csv)
    download_if_missing(FDROID_URL, fdroid_json)

    # 1. Build independent held-out test set first and record blocked keys
    test_rows: list[dict] = []
    blocked_names: set[str] = set()
    blocked_pkgs: set[str] = set()
    for app_name, pkg, label in HELD_OUT_TEST_SET:
        blocked_names.add(normalize_name(app_name))
        blocked_pkgs.add(normalize_package(pkg))
        test_rows.append({
            "app_name": app_name,
            "package_id": pkg,
            "input_text": format_model_input(app_name, pkg),
            "label": label,
            "source": "heldout_manual",
        })

    # 2. Load public datasets + seeds + domain apps, filtering out ANY test overlap
    play_rows, play_skipped = load_playstore_rows(playstore_csv)
    fdroid_rows, fdroid_skipped = load_fdroid_rows(fdroid_json)
    seed_rows = [
        {"app_name": a, "package_id": p, "label": l, "source": "dart_seed"}
        for a, p, l in (DART_PACKAGE_SEEDS + DART_KEYWORD_SEEDS)
    ]
    domain_rows = [
        {"app_name": a, "package_id": p, "label": l, "source": "domain_india_global"}
        for a, p, l in TRAIN_DOMAIN_APPS
    ]

    combined_pool = seed_rows + domain_rows + fdroid_rows + play_rows
    deduped_pool: list[dict] = []
    seen_keys: set[tuple[str, str]] = set()
    removed_test_overlap = 0

    for r in combined_pool:
        n_name = normalize_name(r["app_name"])
        n_pkg = normalize_package(r["package_id"])
        if n_name in blocked_names or (n_pkg and n_pkg in blocked_pkgs):
            removed_test_overlap += 1
            continue
        key = (n_name, n_pkg)
        if not n_name or key in seen_keys:
            continue
        seen_keys.add(key)
        deduped_pool.append(r)

    pool_df = pd.DataFrame(deduped_pool)

    # 3. Stratified train / val split (85% train, 15% val) BEFORE augmentation
    train_base_df, val_df = train_test_split(
        pool_df,
        test_size=0.15,
        random_state=SEED,
        stratify=pool_df["label"],
    )

    # 4. Augment training split ONLY (moderate, class-balanced sampling + augmentation)
    #    Cap majority classes so utility/entertainment don't swamp social/deep_work/learning.
    train_rows = train_base_df.to_dict("records")
    by_class: dict[str, list[dict]] = {lbl: [] for lbl in CATEGORY_LABELS}
    for r in train_rows:
        by_class[r["label"]].append(r)

    target_per_class = 2200
    balanced_train_rows: list[dict] = []
    for lbl in CATEGORY_LABELS:
        items = by_class[lbl]
        curated = [r for r in items if r["source"] in {"dart_seed", "domain_india_global"}]
        other = [r for r in items if r["source"] not in {"dart_seed", "domain_india_global"}]
        rng.shuffle(other)

        if len(items) > target_per_class:
            # Keep all curated seeds + sample remaining up to target_per_class
            keep = curated + other[: max(0, target_per_class - len(curated))]
            # Add light augmentation on curated items
            aug = []
            for r in curated:
                aug.extend(augment_training_row(r, rng))
            balanced_train_rows.extend(keep + aug)
        else:
            # Keep all real rows, then expand curated + F-Droid/Play variants up to target_per_class
            expanded = list(items)
            for r in curated:
                expanded.extend([r, r])
                expanded.extend(augment_training_row(r, rng))
            aug_pool = []
            for r in other:
                aug_pool.extend(augment_training_row(r, rng))
            rng.shuffle(aug_pool)
            needed = max(0, target_per_class - len(expanded))
            expanded.extend(aug_pool[:needed])
            # If still below target_per_class, oversample curated/real rows cleanly
            if len(expanded) < target_per_class:
                extra_pool = curated * 3 + other
                rng.shuffle(extra_pool)
                while len(expanded) < target_per_class and extra_pool:
                    expanded.append(extra_pool[len(expanded) % len(extra_pool)])
            balanced_train_rows.extend(expanded)

    train_full_df = pd.DataFrame(balanced_train_rows)

    for df in (train_full_df, val_df):
        df["input_text"] = [
            format_model_input(a, p) for a, p in zip(df["app_name"], df["package_id"])
        ]
    test_df = pd.DataFrame(test_rows)

    # Shuffle deterministically
    train_full_df = train_full_df.sample(frac=1.0, random_state=SEED).reset_index(drop=True)
    val_df = val_df.sample(frac=1.0, random_state=SEED).reset_index(drop=True)

    train_full_df.to_csv(DATA_DIR / "train.csv", index=False)
    val_df.to_csv(DATA_DIR / "val.csv", index=False)
    test_df.to_csv(DATA_DIR / "test_heldout.csv", index=False)

    summary = {
        "sources": {
            "google_playstore_csv": {
                "url": PLAYSTORE_URL,
                "license": "GPL-3.0",
                "mapped_rows": len(play_rows),
                "skipped_categories": play_skipped,
            },
            "fdroid_index_json": {
                "url": FDROID_URL,
                "license": "F-Droid Open Index Metadata (AGPL/open repository data)",
                "mapped_rows": len(fdroid_rows),
                "skipped": fdroid_skipped,
            },
            "dart_seed_rows": len(seed_rows),
            "domain_india_global_rows": len(domain_rows),
        },
        "dedup_and_leakage_guard": {
            "removed_test_overlap_rows": removed_test_overlap,
            "unique_pool_rows_before_aug": len(pool_df),
        },
        "splits": {
            "train_base_rows": len(train_base_df),
            "train_augmented_rows": len(train_full_df),
            "val_rows": len(val_df),
            "test_heldout_rows": len(test_df),
        },
        "class_distribution": {
            "train": train_full_df["label"].value_counts().reindex(CATEGORY_LABELS, fill_value=0).to_dict(),
            "val": val_df["label"].value_counts().reindex(CATEGORY_LABELS, fill_value=0).to_dict(),
            "test_heldout": test_df["label"].value_counts().reindex(CATEGORY_LABELS, fill_value=0).to_dict(),
        },
    }
    (RESULTS_DIR / "dataset_summary.json").write_text(
        json.dumps(summary, indent=2), encoding="utf-8"
    )
    print(json.dumps(summary, indent=2))


if __name__ == "__main__":
    main()
