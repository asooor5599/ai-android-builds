import 'package:firebase_core/firebase_core.dart' show FirebaseOptions;
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kIsWeb, TargetPlatform;

class DefaultFirebaseOptions {
  static FirebaseOptions get currentPlatform {
    if (kIsWeb) throw UnsupportedError('Web not configured');
    switch (defaultTargetPlatform) {
      case TargetPlatform.android:
        return android;
      case TargetPlatform.iOS:
        return ios;
      default:
        throw UnsupportedError('Platform not supported');
    }
  }

  //for test
  /* static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyCe1BDpfXrn0itdCqFsH_4KKy1JJgyDf-M',
    appId: '1:79187442108:android:7e5cd0ab3515fdc079d3b9',
    messagingSenderId: '79187442108',
    projectId: 'test-b391d',
    storageBucket: 'test-b391d.firebasestorage.app',
  );*/

  static const FirebaseOptions android = FirebaseOptions(
    apiKey: 'AIzaSyDNjMrD0WtzUlQcpExe82HnSEJPhtgjPwk',
    appId: '1:107228606802:android:6ded7460ef354e03',
    messagingSenderId: '107228606802',
    projectId: 'hdf-store',
    storageBucket: 'hdf-store.firebasestorage.app',
  );

  static const FirebaseOptions ios = FirebaseOptions(
    apiKey: 'AIzaSyCMGYpUo19JxF-0Lwn20lWk9Qwqr1n5PkA',
    appId: '1:107228606802:ios:6ded7460ef354e03',
    messagingSenderId: '107228606802',
    projectId: 'hdf-store',
    databaseURL: 'https://hdf-store.firebaseio.com',
    storageBucket: 'hdf-store.firebasestorage.app',
    androidClientId:
        '107228606802-19rqiqkfk7uafr9prbt3hbo6j1jfvbov.apps.googleusercontent.com',
    iosClientId:
        '107228606802-aj1m6vjr3k60r5thq05cevies2937h4a.apps.googleusercontent.com',
    iosBundleId: 'com.tasawk.hdfstore',
  );
}
