part of 'enrollment_screen.dart';

String _tr(BuildContext context, String en, String si, String ta) =>
    switch (Localizations.localeOf(context).languageCode) {
      'si' => si,
      'ta' => ta,
      _ => en,
    };

Widget _notice(BuildContext context, String original) {
  if (Localizations.localeOf(context).languageCode == 'en') {
    return Text(original);
  }
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        _tr(
          context,
          original,
          'ඔබේ අනන්‍යතාව තහවුරු කර මෙම දුරකථනයට යෙදුම භාවිත කිරීමට අවසර දීම සඳහා පමණක් ආයතනය ඔබේ නම, ඡායාරූපය, ඔබ ලබා දෙන සේවක හෝ ජංගම අංකය හා දුරකථන විස්තර රැස් කරයි. ආයතනයේ සමාලෝචකයන්ට මෙම තොරතුරු පෙනේ. පෞද්ගලික ඡායාරූපය වරකට තත්පර 60ක් පමණක් පෙන්වයි. ආපසු එවූ හෝ ප්‍රතික්ෂේප කළ ඉල්ලීම්වල ඡායාරූප දින 30කට පසු මකා දමයි.',
          'உங்கள் அடையாளத்தை உறுதிப்படுத்தவும் இந்தத் தொலைபேசியில் செயலியைப் பயன்படுத்த அனுமதிக்கவும் மட்டுமே நிறுவனம் உங்கள் பெயர், படம், நீங்கள் தரும் பணியாளர் அல்லது கைபேசி எண் மற்றும் சாதன விவரங்களைச் சேகரிக்கிறது. நிறுவன மதிப்பாய்வாளர்கள் இவற்றைப் பார்க்கலாம். தனிப்பட்ட படம் ஒவ்வொரு முறையும் 60 வினாடிகளுக்குக் காட்டப்படும். திருப்பிய அல்லது நிராகரித்த கோரிக்கைகளின் படங்கள் 30 நாட்களுக்குப் பிறகு நீக்கப்படும்.',
        ),
      ),
      Text(original),
    ],
  );
}

String _failureText(BuildContext context, EnrollmentFailure failure) {
  final en = enrollmentMessage(failure);
  final until = failure.lockedUntil?.toLocal();
  final time = until == null
      ? ''
      : TimeOfDay.fromDateTime(until).format(context);
  final (si, ta) = switch (failure.code) {
    'INVALID_CREDENTIALS' => (
      'පරිශීලක නාමය හෝ මුරපදය වැරදියි. කළමනාකරුගෙන් විමසන්න.',
      'பயனர் பெயர் அல்லது கடவுச்சொல் தவறு. மேலாளரிடம் சரிபார்க்கவும்.',
    ),
    'ENROLLMENT_LOCKED' when until != null => (
      '$time පසු නැවත උත්සාහ කරන්න.',
      '$timeக்குப் பிறகு மீண்டும் முயலவும்.',
    ),
    'ENROLLMENT_LOCKED' => (
      'විනාඩි 15කට පිවිසුම අගුළු දමා ඇත.',
      '15 நிமிடங்களுக்கு உள்நுழைவு பூட்டப்பட்டுள்ளது.',
    ),
    'ENROLLMENT_TICKET_INVALID' => (
      'පිවිසුම කල් ඉකුත් වී ඇත. නැවත පිවිසෙන්න.',
      'உள்நுழைவு காலாவதியானது. மீண்டும் உள்நுழையவும்.',
    ),
    'ENROLLMENT_PHOTO_REQUIRED' => (
      'ඡායාරූපයක් එක් කරන්න.',
      'படத்தைச் சேர்க்கவும்.',
    ),
    'PHOTO_TOO_LARGE' => (
      '8 MB ට අඩු ඡායාරූපයක් තෝරන්න.',
      '8 MB க்கும் சிறிய படத்தைத் தேர்ந்தெடுக்கவும்.',
    ),
    'ENROLLMENT_PHOTO_INVALID' || 'PHOTO_PICKER_FAILED' => (
      'පැහැදිලි JPG හෝ PNG ඡායාරූපයක් තෝරන්න.',
      'தெளிவான JPG அல்லது PNG படத்தைத் தேர்ந்தெடுக்கவும்.',
    ),
    'ENROLLMENT_FIELDS_INVALID' => (
      'නම, සේවක අංකය හා ජංගම අංකය පරීක්ෂා කරන්න.',
      'பெயர், பணியாளர் எண் மற்றும் கைபேசி எண்ணைச் சரிபார்க்கவும்.',
    ),
    'ENROLLMENT_BRANCH_INVALID' => (
      'ශාඛාව නැවත තෝරන්න.',
      'கிளையை மீண்டும் தேர்ந்தெடுக்கவும்.',
    ),
    'ENROLLMENT_DEVICE_APPROVED' => (
      'මෙම දුරකථනය දැනටමත් අනුමතයි. කළමනාකරුගෙන් විමසන්න.',
      'இந்தத் தொலைபேசிக்கு ஏற்கெனவே அனுமதி உண்டு. மேலாளரிடம் கேட்கவும்.',
    ),
    'ENROLLMENT_REQUEST_NOT_FOUND' => (
      'ඉල්ලීම සොයාගත නොහැක. නැවත පිවිසෙන්න.',
      'கோரிக்கை கிடைக்கவில்லை. மீண்டும் உள்நுழையவும்.',
    ),
    'ENROLLMENT_SIGN_IN_LIMITED' => (
      'විනාඩි දෙකකට පසු නැවත බලන්න.',
      'இரண்டு நிமிடங்களுக்குப் பிறகு முயலவும்.',
    ),
    'ENROLLMENT_SIGN_IN_UNAVAILABLE' || 'WORKSPACE_UNAVAILABLE' => (
      'ප්‍රවේශය තහවුරු කිරීමට කළමනාකරුගෙන් විමසන්න.',
      'அணுகலைச் சரிபார்க்க மேலாளரிடம் கேட்கவும்.',
    ),
    'ENROLLMENT_UPLOAD_FAILED' || 'NETWORK_UNAVAILABLE' => (
      'සම්බන්ධතාවය පරීක්ෂා කර නැවත උත්සාහ කරන්න.',
      'இணைப்பைச் சரிபார்த்து மீண்டும் முயலவும்.',
    ),
    'DEVICE_KEY_UNAVAILABLE' || 'DEVICE_KEY_FAILED' => (
      'ආරක්ෂිත යතුර සැකසිය නොහැක. යෙදුම නැවත අරඹන්න.',
      'பாதுகாப்பு விசையை உருவாக்க முடியவில்லை. செயலியை மீண்டும் தொடங்கவும்.',
    ),
    _ => (
      'මඳ වේලාවකින් නැවත උත්සාහ කරන්න.',
      'சிறிது நேரத்தில் மீண்டும் முயலவும்.',
    ),
  };
  return _tr(context, en, si, ta);
}
