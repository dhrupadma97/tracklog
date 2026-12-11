// Every word the TrackLog Field app shows, in English and Hindi.
//
// The owner (9 Dec 2026): "Include Hindi as a language, both options." Each
// string is written once here with both languages side by side, so a new
// string cannot be added in one language only (`_t` takes both).
//
// Hindi is everyday spoken Hindi in Devanagari, the way a technician at the
// track would say it. Product names and codes stay as they are (Bisleri,
// NATRAX, MOICARS, kWh, JCB, Vbox). Digits stay 0-9.
//
// No money in this app: no rupees, rates or totals in any string. The
// approvals side (main TrackLog app) is where prices are shown.

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/field_submission_service.dart' show FieldRefusalReason;
import '../../services/natrax_service_catalog.dart';

enum FieldLang { en, hi }

/// The chosen language, remembered on the phone.
class FieldLangController extends ValueNotifier<FieldLang> {
  FieldLangController([super.value = FieldLang.en]);

  static const prefsKey = 'tracklog_field_lang';

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      value = prefs.getString(prefsKey) == 'hi' ? FieldLang.hi : FieldLang.en;
    } catch (_) {
      // Prefs unreadable: stay in English.
    }
  }

  Future<void> set(FieldLang lang) async {
    value = lang;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefsKey, lang.name);
    } catch (_) {}
  }
}

class FieldStrings {
  final FieldLang lang;
  const FieldStrings(this.lang);

  bool get isHindi => lang == FieldLang.hi;
  String _t(String en, String hi) => isHindi ? hi : en;

  // ── General ────────────────────────────────────────────────────────────
  String get appTitle => 'TrackLog Field';

  /// The website's brand line, the same in both languages (a name, like
  /// the app's own).
  String get poweredBy => 'POWERED BY GOODYEAR SightLine';
  String get language => _t('Language', 'भाषा');
  String get today => _t('Today', 'आज');
  String get yesterday => _t('Yesterday', 'कल');
  String get tabToday => _t('Today', 'आज');
  String get tabMine => _t('My entries', 'मेरी एंट्री');
  String get signOut => _t('Sign out', 'साइन आउट');
  String get cancel => _t('Cancel', 'रद्द करें');
  String get ok => _t('OK', 'ठीक है');
  String get save => _t('Save', 'सेव करें');
  String get retry => _t('Try again', 'फिर कोशिश करें');
  String get refresh => _t('Refresh', 'फिर से देखें');
  String get yes => _t('Yes', 'हाँ');
  String get no => _t('No', 'नहीं');
  String get remove => _t('Remove', 'हटाएँ');
  String get none => _t('None', 'कुछ नहीं');
  String get less => _t('Less', 'कम करें');
  String get more => _t('More', 'बढ़ाएँ');
  String get typeNumber => _t('Type the number', 'नंबर लिखें');
  String get badNumber => _t('Type a number, like 12 or 42.5', 'नंबर लिखें, जैसे 12 या 42.5');
  String signedInAs(String email) => _t('Signed in as $email', '$email से साइन इन');

  // ── Sign in: a name, nothing else (9 Dec 2026) ─────────────────────────
  String get signInIntro => _t('Type your name and tap Continue. Then Dhrupad approves this phone.',
      'अपना नाम लिखें और "आगे बढ़ें" दबाएँ। फिर ध्रुपद इस फ़ोन को मंज़ूरी देंगे।');
  String get yourName => _t('Your name', 'आपका नाम');
  String get continueButton => _t('Continue', 'आगे बढ़ें');
  String get needName => _t('Type your name', 'अपना नाम लिखें');
  String get signOutTitle => _t('Sign out?', 'साइन आउट करें?');
  String get signOutBody =>
      _t('This phone will need approval again.', 'इस फ़ोन को फिर से मंज़ूरी लेनी होगी।');

  // ── Errors, in plain words ─────────────────────────────────────────────
  String get noSignal => _t('No signal. Try again when you have signal.',
      'सिग्नल नहीं है। सिग्नल आने पर फिर कोशिश करें।');
  String get signInOff =>
      _t('Sign-in is not switched on yet. Ask Dhrupad.', 'साइन इन अभी चालू नहीं हुआ है। ध्रुपद से पूछें।');
  String get tooManyTries => _t('Too many tries just now. Wait a few minutes, then try again.',
      'अभी बहुत बार कोशिश हुई है। कुछ मिनट रुककर फिर कोशिश करें।');
  String get notSetUp =>
      _t("The app isn't switched on yet. Ask Dhrupad.", 'ऐप अभी चालू नहीं हुआ है। ध्रुपद से पूछें।');
  String get notAllowed =>
      _t("This account isn't allowed to do that.", 'इस खाते को यह करने की इजाज़त नहीं है।');
  String get somethingWrong =>
      _t('Something went wrong. Try again.', 'कुछ गड़बड़ हो गई। फिर कोशिश करें।');
  String get alreadyDecided => _t(
      'This entry has already been checked, so it can no longer be changed or withdrawn.',
      'यह एंट्री पहले ही जाँची जा चुकी है, इसलिए अब इसे बदला या वापस नहीं लिया जा सकता।');

  // ── Access ─────────────────────────────────────────────────────────────
  String get checkingAccount => _t('Checking your account…', 'खाता जाँच रहे हैं…');
  String get askTitle => _t('Ask for access', 'इजाज़त माँगें');
  String get askIntro => _t('Dhrupad needs to approve your account before you can send entries.',
      'एंट्री भेजने से पहले ध्रुपद को आपका खाता मंज़ूर करना होगा।');
  String get phoneOptional => _t('Phone (optional)', 'फ़ोन (ज़रूरी नहीं)');
  String get askButton => _t('Ask for access', 'इजाज़त माँगें');
  String get waitingTitle =>
      _t('Waiting for Dhrupad to approve your account', 'ध्रुपद की मंज़ूरी का इंतज़ार है');
  String get waitingBody => _t(
      "You'll be able to send entries once your access is approved. This page checks by itself every few seconds.",
      'मंज़ूरी मिलते ही आप एंट्री भेज पाएँगे। यह पेज हर कुछ सेकंड में अपने आप जाँचता है।');
  String get accessApproved => _t('Approved! You can send entries now.', 'मंज़ूरी मिल गई! अब आप एंट्री भेज सकते हैं।');
  String get stillWaiting => _t('Still waiting.', 'अभी भी इंतज़ार है।');
  String get blockedTitle =>
      _t("This account can't send entries", 'इस खाते से एंट्री नहीं भेजी जा सकती');
  String get blockedBody => _t('Speak to Dhrupad if you think this is wrong.',
      'अगर यह गलत लगे तो ध्रुपद से बात करें।');

  // ── Trial build (9 Dec 2026) ───────────────────────────────────────────
  String get trialStrip => _t('TRIAL: practice entries only. Nothing is added to the records.',
      'ट्रायल: सिर्फ़ अभ्यास की एंट्री। रिकॉर्ड में कुछ नहीं जुड़ेगा।');

  // ── Today's entry ──────────────────────────────────────────────────────
  String get prevDay => _t('Day before', 'पिछला दिन');
  String get nextDay => _t('Next day', 'अगला दिन');
  String get pickDate => _t('Pick a day', 'दिन चुनें');

  // ── Week: a whole week's attendance at once (9 Dec 2026) ───────────────
  String get tabWeek => _t('Week', 'हफ़्ता');
  String get prevWeek => _t('Week before', 'पिछला हफ़्ता');
  String get nextWeek => _t('Next week', 'अगला हफ़्ता');

  /// '7 – 13 Dec', '30 Nov – 6 Dec' / '7 – 13 दिसंबर'.
  String weekRange(DateTime a, DateTime b) {
    final m = isHindi ? _monHi : _monEn;
    return a.month == b.month
        ? '${a.day} – ${b.day} ${m[b.month - 1]}'
        : '${a.day} ${m[a.month - 1]} – ${b.day} ${m[b.month - 1]}';
  }

  String weekHint(String main) => _t(
      '$main is ticked on every day (head count 1). Tap a name to add a 2nd or 3rd person on any day.',
      'हर दिन $main पर टिक है (कुल लोग 1)। किसी दिन दूसरा या तीसरा व्यक्ति जोड़ने के लिए उसके नाम पर टैप करें।');
  String get sundayHint =>
      _t('Sunday starts empty. Tick it if anyone worked.', 'रविवार खाली है। अगर किसी ने काम किया तो टिक करें।');
  String get weekTimesHint => _t(
      'Times are 8:30 AM – 5:30 PM. To change them, or to add Bisleri and the rest, open the day.',
      'समय सुबह 8:30 – शाम 5:30 रहेगा। समय बदलने या बिसलेरी वगैरह जोड़ने के लिए दिन खोलें।');
  String weekTotal(int n) => _t('This week: $n man-days', 'इस हफ़्ते कुल हाज़िरी: $n');
  String get dayNew => _t('Not sent', 'नहीं भेजा');
  String get dayWaiting => _t('Waiting', 'मंज़ूरी बाकी');
  String get dayApproved => _t('Approved', 'मंज़ूर');
  String dayOther(String programme) => _t('Sent under $programme', '$programme में भेजा');
  String get dayNotYet => _t('Not yet', 'अभी नहीं');
  String get dayTooOld => _t('Too old', 'बहुत पुराना');
  String get dayEmptied => _t('Nobody ticked. To drop this day, withdraw it in My entries.',
      'किसी पर टिक नहीं है। यह दिन हटाने के लिए "मेरी एंट्री" में वापस लें।');
  String get openDay => _t('Open day', 'दिन खोलें');
  String weekSend(int n) =>
      _t(n == 1 ? 'Send 1 day for approval' : 'Send $n days for approval', '$n दिन मंज़ूरी के लिए भेजें');
  String get weekNothing => _t('Nothing new to send for this week.', 'इस हफ़्ते भेजने के लिए कुछ नया नहीं है।');
  String get askExtraTitle => _t('Was anyone else there?', 'क्या कोई और भी था?');
  String get askExtraBody => _t('Any day with 2 or 3 people? Check each day before sending.',
      'किसी दिन 2 या 3 लोग थे? भेजने से पहले हर दिन देख लें।');
  String get askExtraFix => _t('Yes, add them', 'हाँ, जोड़ना है');
  String get askExtraSend => _t('No, send', 'नहीं, भेजें');
  String peopleOn(int n) => _t(n == 1 ? '1 person' : '$n people', '$n लोग');
  String weekSent(int n) =>
      _t(n == 1 ? '1 day sent for approval' : '$n days sent for approval', '$n दिन मंज़ूरी के लिए भेज दिए');
  String weekSaved(int n) =>
      _t(n == 1 ? '1 day saved on the phone' : '$n days saved on the phone', '$n दिन फ़ोन में सेव हो गए');
  String get programme => _t('Programme', 'प्रोग्राम');
  String get moreProgrammes => _t('More', 'और');
  String get attendance => _t('Attendance', 'हाज़िरी');
  String get attendanceHint => _t('Tick who came.', 'जो आए, उन पर टिक करें।');
  String headCount(int n) => _t('Head count: $n', 'कुल लोग: $n');
  String get timeIn => _t('In', 'आने का समय');
  String get timeOut => _t('Out', 'जाने का समय');
  String get addName => _t('+ Add a name', '+ नाम जोड़ें');
  String get addNameTitle => _t('Add a name', 'नाम जोड़ें');
  String get personName => _t('Name', 'नाम');
  String get add => _t('Add', 'जोड़ें');
  String get noRoster =>
      _t('No names yet. Add the people who came.', 'अभी कोई नाम नहीं है। जो आए उनके नाम जोड़ें।');
  String get rosterOffline => _t(
      "Couldn't load the name list. Add names by hand, or pull down to try again.",
      'नामों की लिस्ट नहीं खुली। नाम खुद जोड़ें, या नीचे खींचकर फिर कोशिश करें।');
  String outBeforeIn(String name) => _t('$name: the Out time is before the In time.',
      '$name: जाने का समय, आने के समय से पहले है।');
  String get pickTime => _t('Choose the time', 'समय चुनें');
  String get hour => _t('Hour', 'घंटा');
  String get minute => _t('Minute', 'मिनट');

  String get usedToday => _t('What was used', 'क्या इस्तेमाल हुआ');
  String get bisleri => _t('Bisleri water (20 L jars)', 'बिसलेरी पानी (20 लीटर जार)');
  String jars(int n) => _t(n == 1 ? '1 jar' : '$n jars', '$n जार');
  String get ev => _t('EV charging', 'ईवी चार्जिंग');
  String get kwhHint => _t('Units from the charger (kWh). Tap the number to type, e.g. 42.5',
      'चार्जर की यूनिट (kWh)। नंबर दबाकर लिखें, जैसे 42.5');
  String kwh(String v) => '$v kWh';
  String get deadWeight => _t('Dead weight', 'डेड वेट');
  String get moicarsBlock => _t('MOICARS block today', 'आज MOICARS ब्लॉक');
  String get natraxDw => _t('NATRAX dead weight', 'NATRAX डेड वेट');
  String get tons => _t('Tons', 'टन');
  String tonsValue(String v) => _t('$v tons', '$v टन');
  String get bags => _t('Bags', 'बैग');
  String bagsValue(int n) => _t(n == 1 ? '1 bag' : '$n bags', '$n बैग');
  String get firstDay => _t('First day', 'पहला दिन');
  String get lastDay => _t('Last day', 'आखिरी दिन');
  String days(int n) => _t(n == 1 ? '1 day' : '$n days', '$n दिन');
  String get rims => _t('Rims rental', 'रिम किराया');
  String rimsValue(int n) => _t(n == 1 ? '1 rim' : '$n rims', '$n रिम');
  String get workshop => _t('Workshop bay used', 'वर्कशॉप इस्तेमाल हुआ');
  String get workshopShort => _t('Workshop', 'वर्कशॉप');
  String get moreServices => _t('More NATRAX services', 'NATRAX की और सेवाएँ');
  String get somethingElse => _t('Something else', 'कुछ और');
  String get itemName => _t('What was it?', 'क्या था?');
  String get howMany => _t('How many', 'कितने');
  String get addAnother => _t('+ Add another', '+ और जोड़ें');
  String get used => _t('Used', 'इस्तेमाल हुआ');
  String get bagsPerDay => _t('Bags each day', 'रोज़ कितने बैग');
  String usedCount(int n) => _t('$n used', '$n इस्तेमाल');
  String get note => _t('Note (optional)', 'नोट (ज़रूरी नहीं)');
  String get noteHint => _t('Anything Dhrupad should know', 'ध्रुपद को कुछ बताना हो तो लिखें');
  String get send => _t('Send for approval', 'मंज़ूरी के लिए भेजें');
  String get sendChanges => _t('Send changes', 'बदलाव भेजें');
  String get sending => _t('Sending…', 'भेज रहे हैं…');

  String get nothingToSend => _t('Nothing to send yet. Tick who came, or add what was used.',
      'भेजने के लिए कुछ नहीं है। जो आए उन पर टिक करें, या जो इस्तेमाल हुआ वह जोड़ें।');
  String get pickProgramme => _t('Choose the programme first.', 'पहले प्रोग्राम चुनें।');
  String get dwNeedsTons =>
      _t('NATRAX dead weight: put in the tons.', 'NATRAX डेड वेट: टन लिखें।');
  String daysWrong(String name) => _t('$name: the last day is before the first day.',
      '$name: आखिरी दिन, पहले दिन से पहले है।');
  String get otherNeedsName =>
      _t('Something else: write what it was.', 'कुछ और: लिखें कि क्या था।');
  String get earlierNotLoaded => _t(
      "Couldn't find the entry you sent earlier. Pull down to refresh, then send again.",
      'पहले भेजी एंट्री नहीं मिली। नीचे खींचकर रिफ़्रेश करें, फिर दोबारा भेजें।');

  String get sentTitle => _t('Sent for approval', 'मंज़ूरी के लिए भेज दिया');
  String get sentBody => _t('Dhrupad will check it. You can still change it until it is checked.',
      'ध्रुपद इसे देखेंगे। तब तक आप इसे बदल सकते हैं।');
  String get savedTitle => _t('Saved on the phone', 'फ़ोन में सेव हो गया');
  String get savedBody =>
      _t('It will be sent when there is signal.', 'सिग्नल मिलते ही भेज दिया जाएगा।');
  String outboxBanner(int n) => _t(
      n == 1
          ? '1 entry is saved on the phone. It will be sent when there is signal.'
          : '$n entries are saved on the phone. They will be sent when there is signal.',
      n == 1
          ? '1 एंट्री फ़ोन में सेव है। सिग्नल मिलते ही भेज दी जाएगी।'
          : '$n एंट्री फ़ोन में सेव हैं। सिग्नल मिलते ही भेज दी जाएँगी।');
  String get sendNow => _t('Send now', 'अभी भेजें');

  /// An entry the database turned down for good (FieldSubmissionService.flush).
  String refusedBanner(DateTime day, FieldRefusalReason r) {
    final d = shortDate(day);
    return switch (r) {
      FieldRefusalReason.notAllowed => _t(
          '$d: not sent. Your account cannot send entries right now. Ask Dhrupad to check your access.',
          '$d: नहीं भेजी गई। अभी आपका खाता एंट्री नहीं भेज सकता। ध्रुपद से अपनी अनुमति जाँचने को कहें।'),
      FieldRefusalReason.decided => _t(
          '$d: this change was not sent, because the entry had already been checked. Make a new entry if something is missing.',
          '$d: यह बदलाव नहीं भेजा गया, क्योंकि एंट्री पहले ही जाँची जा चुकी थी। कुछ छूटा हो तो नई एंट्री बनाएँ।'),
      FieldRefusalReason.invalid => _t(
          '$d: not sent. Something in it was not accepted. Ask Dhrupad.',
          '$d: नहीं भेजी गई। इसमें कुछ स्वीकार नहीं हुआ। ध्रुपद से पूछें।'),
    };
  }
  String get editingBanner => _t('You already sent this day. Changes will update that entry.',
      'यह दिन आप भेज चुके हैं। बदलाव उसी एंट्री में जाएँगे।');
  String get approvedBanner => _t(
      'Dhrupad has already approved an entry for this day. Sending again makes a new entry to be checked.',
      'इस दिन की एक एंट्री ध्रुपद मंज़ूर कर चुके हैं। फिर भेजने पर नई एंट्री बनेगी।');
  String get leaveTitle => _t('Leave without sending?', 'बिना भेजे छोड़ें?');
  String get leaveBody =>
      _t('Your changes for this day are not sent yet.', 'इस दिन के बदलाव अभी भेजे नहीं गए हैं।');
  String get stay => _t('Stay', 'रुकें');
  String get leave => _t('Leave', 'छोड़ें');

  // ── My entries ─────────────────────────────────────────────────────────
  String get mineIntro => _t('The last 60 days', 'पिछले 60 दिन');
  String get noEntries => _t('No entries yet.', 'अभी कोई एंट्री नहीं है।');
  String get statusWaiting => _t('Waiting', 'मंज़ूरी बाकी');
  String get statusApproved => _t('Approved', 'मंज़ूर');
  String get statusRejected => _t('Not approved', 'मंज़ूर नहीं');
  String get statusWithdrawn => _t('Withdrawn', 'वापस लिया');
  String newsApproved(String day) =>
      _t('Dhrupad approved your entry for $day.', 'ध्रुपद ने $day की एंट्री मंज़ूर कर दी।');
  String newsRejected(String day) =>
      _t('Dhrupad did not approve your entry for $day.', 'ध्रुपद ने $day की एंट्री मंज़ूर नहीं की।');
  String newsMany(int approved, int rejected) => _t(
      'Dhrupad decided ${approved + rejected} of your entries: $approved approved, $rejected not approved.',
      'ध्रुपद ने आपकी ${approved + rejected} एंट्री देखीं: $approved मंज़ूर, $rejected मंज़ूर नहीं।');
  String get statusOnPhone => _t('On the phone, not sent yet', 'फ़ोन में, अभी भेजी नहीं');
  String reason(String r) => _t('Reason: $r', 'वजह: $r');
  String get correct => _t('Correct it', 'ठीक करें');
  String get withdraw => _t('Withdraw', 'वापस लें');
  String get withdrawTitle => _t('Withdraw this entry?', 'यह एंट्री वापस लें?');
  String get withdrawBody =>
      _t('Dhrupad will not see it any more.', 'ध्रुपद को यह एंट्री अब नहीं दिखेगी।');
  String get withdrawnDone => _t('Withdrawn.', 'वापस ले लिया।');
  String get mineLoadFailed => _t("Couldn't load your entries. Pull down to try again.",
      'आपकी एंट्री नहीं खुलीं। नीचे खींचकर फिर कोशिश करें।');
  String people(int n) => _t(n == 1 ? '1 person' : '$n people', n == 1 ? '1 व्यक्ति' : '$n लोग');
  String get nothingLogged => _t('Nothing logged', 'कुछ दर्ज नहीं');

  // ── Dates and times ────────────────────────────────────────────────────
  static const _wdEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _wdHi = ['सोम', 'मंगल', 'बुध', 'गुरु', 'शुक्र', 'शनि', 'रवि'];
  static const _monEn = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];
  static const _monHi = [
    'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून',
    'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर'
  ];

  /// 'Wed 9 Dec' / 'बुध, 9 दिसंबर'.
  String date(DateTime d) => isHindi
      ? '${_wdHi[d.weekday - 1]}, ${d.day} ${_monHi[d.month - 1]}'
      : '${_wdEn[d.weekday - 1]} ${d.day} ${_monEn[d.month - 1]}';

  /// '9 Dec' / '9 दिसंबर'.
  String shortDate(DateTime d) =>
      isHindi ? '${d.day} ${_monHi[d.month - 1]}' : '${d.day} ${_monEn[d.month - 1]}';

  /// 'Today · Wed 9 Dec', 'Yesterday · Tue 8 Dec', or just the date.
  String dayLabel(DateTime d, DateTime now) {
    final a = DateTime(d.year, d.month, d.day);
    final t = DateTime(now.year, now.month, now.day);
    final diff = t.difference(a).inDays;
    if (diff == 0) return '$today · ${date(d)}';
    if (diff == 1) return '$yesterday · ${date(d)}';
    return date(d);
  }

  /// '08:30' → '8:30 AM' / 'सुबह 8:30'.
  String time(String hhmm) {
    final parts = hhmm.split(':');
    final h = int.tryParse(parts.first) ?? 0;
    final m = parts.length > 1 ? parts[1].padLeft(2, '0') : '00';
    final h12 = h % 12 == 0 ? 12 : h % 12;
    if (!isHindi) return '$h12:$m ${h < 12 ? 'AM' : 'PM'}';
    final part = switch (h) {
      >= 4 && < 12 => 'सुबह',
      >= 12 && < 16 => 'दोपहर',
      >= 16 && < 20 => 'शाम',
      _ => 'रात',
    };
    return '$part $h12:$m';
  }

  // ── Items in / out (10 Dec 2026): tyres, vehicles, tools ──────────────
  String get tabItems => _t('Items', 'सामान');
  String get itemsTitle => _t('Items in / out', 'सामान आया / गया');
  String get itemIn => _t('Received', 'आया');
  String get itemOut => _t('Sent out', 'भेजा');
  String get itemWhat => _t('What is it?', 'क्या है?');
  String get kindTyre => _t('Tyre', 'टायर');
  String get kindVehicle => _t('Vehicle', 'गाड़ी');
  String get kindTool => _t('Tool', 'औज़ार');
  String get itemDate => _t('Day', 'दिन');
  String get tyreSize => _t('Tyre size', 'टायर साइज़');
  String get brandPattern => _t('Brand / pattern', 'ब्रांड / पैटर्न');
  String get specCode => _t('Spec / test code', 'स्पेक / टेस्ट कोड');
  String get howManyTyres => _t('How many tyres', 'कितने टायर');
  String get howManyTools => _t('How many', 'कितने');
  String get unitTyres => _t('tyres', 'टायर');
  String get unitPieces => _t('pcs', 'नग');
  String get serials => _t('Serial / DOT numbers (if any)', 'सीरियल / DOT नंबर (अगर हों)');
  String get serialsHint => _t('One per line, or with commas', 'हर लाइन में एक, या कॉमा लगाकर');
  String serialCountOff(int n, String q) =>
      _t('$n serial numbers for $q tyres. Check before saving.',
          '$q टायर के लिए $n सीरियल नंबर। सेव करने से पहले देख लें।');
  String get regNumber => _t('Vehicle number', 'गाड़ी नंबर');
  String get makeModel => _t('Make / model', 'कंपनी / मॉडल');
  String get odometer => _t('Odometer, km (if known)', 'मीटर रीडिंग, km (अगर पता हो)');
  String get toolName => _t('Tool name', 'औज़ार का नाम');
  String get fromWhom => _t('Received from', 'किससे आया');
  String get toWhom => _t('Sent to', 'किसको भेजा');
  String get itemProgramme => _t('Programme (if any)', 'प्रोग्राम (अगर हो)');
  String get remarks => _t('Remarks', 'टिप्पणी');
  String get photos => _t('Photos', 'फ़ोटो');
  String get takePhoto => _t('Camera', 'कैमरा');
  String get fromGallery => _t('Gallery', 'गैलरी');
  String photosLimit(int n) => _t('Up to $n photos', 'ज़्यादा से ज़्यादा $n फ़ोटो');
  String get saveItem => _t('Save in register', 'रजिस्टर में सेव करें');
  String get itemSaved => _t('Saved in the register', 'रजिस्टर में सेव हो गया');
  String get itemNeedsSignal =>
      _t('Not saved: it needs signal. What you typed is still here, try again.',
          'सेव नहीं हुआ: नेटवर्क चाहिए। जो लिखा है वह यहीं है, फिर कोशिश करें।');
  String get needSize => _t('Type the tyre size', 'टायर साइज़ लिखें');
  String get needVehicle => _t('Type the vehicle number or model', 'गाड़ी नंबर या मॉडल लिखें');
  String get needToolName => _t('Type the tool name', 'औज़ार का नाम लिखें');
  String get needQuantity => _t('How many? It cannot be 0', 'कितने? 0 नहीं हो सकता');
  String get notFuture => _t('That day has not come yet', 'वह दिन अभी आया नहीं');
  String get recentItems => _t('Logged recently', 'हाल में लिखा');
  String get noItemsYet => _t('Nothing logged yet', 'अभी कुछ नहीं लिखा');
  String get itemsLoadFailed =>
      _t('Could not load the register. Pull down to try again.',
          'रजिस्टर नहीं खुला। नीचे खींचकर फिर कोशिश करें।');
  String get deleteItem => _t('Delete', 'मिटाएँ');
  String get deleteItemQ => _t('Delete this entry?', 'यह एंट्री मिटाएँ?');
  String get deleteItemBody =>
      _t('You can delete your own entry for one day after saving it.',
          'अपनी एंट्री सेव करने के एक दिन तक मिटा सकते हैं।');
  String get itemDeleted => _t('Deleted', 'मिटा दिया');
  String get itemDeleteRefused =>
      _t('Could not delete: only your own entry, within a day. Ask Dhrupad.',
          'नहीं मिटा: सिर्फ़ अपनी एंट्री, एक दिन के अंदर। ध्रुपद से पूछें।');
  String itemBy(String who) => _t('by $who', '$who ने लिखा');

  // ── NATRAX services, by name and unit only (never the rate) ────────────
  static const _svcHi = {
    'S01': 'वज़न काँटा (वे-ब्रिज)',
    'S02': 'वज़न पैड',
    'S03': 'छोटा वर्कशॉप 2-9',
    'S04': 'FAT.3 वर्कशॉप',
    'S05': 'डस्ट टनल टेस्ट DTT-001',
    'S06': 'बड़ा कॉन्फ़्रेंस हॉल',
    'S07': 'मज़दूर (हेल्पर)',
    'S08': 'नाश्ता / खाना',
    'S09': 'बिजली',
    'S10': 'ईवी चार्जिंग',
    'S11': 'डेड वेट',
    'S12': 'JCB किराया',
    'S13': 'रेत के बैग 20/50 kg',
    'S14': 'Vbox बैटरी किराया',
    'S15': 'Vbox 3i किराया',
    'S16': 'बिसलेरी पानी 20 लीटर',
  };

  static const _unitHi = {
    'Per Test': 'प्रति टेस्ट',
    'Per Day': 'प्रति दिन',
    'Per Nos': 'प्रति नग',
    'Per Unit': 'प्रति यूनिट',
    'Per kWh': 'प्रति kWh',
    'Per Ton/Day': 'प्रति टन/दिन',
    'Per Hour': 'प्रति घंटा',
    'Per Nos/Day': 'प्रति नग/दिन',
  };

  /// The service's name in the chosen language. In Hindi the English name is
  /// still shown under it ([serviceSubtitle]) so it matches what NATRAX say.
  String serviceName(NatraxService s) => isHindi ? (_svcHi[s.code] ?? s.name) : s.name;

  /// How it is counted ('per test'), plus the English name in Hindi mode.
  String serviceSubtitle(NatraxService s) => isHindi
      ? '${s.name} · ${_unitHi[s.unit] ?? s.unit}'
      : s.unit.toLowerCase();

  static bool hasHindiFor(String code) => _svcHi.containsKey(code);
}
