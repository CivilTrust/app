import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'app/civiltrust_app.dart';

/// Test-only Web entrypoint: runs the full app (not verification-only) with a
/// simulated identity, so one person with a single CCCD can play the second
/// party from a browser while the phone signs with the real chip.
///
/// Never shipped in the APK or the public Web build: it is only built by
/// `tool/test_party/run.ps1` and refuses to start unless
/// `IDENTITY_MODE=mock`, so it can never read or impersonate a real CCCD.
const _identityMode = String.fromEnvironment('IDENTITY_MODE');

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SemanticsBinding.instance.ensureSemantics();
  if (_identityMode != 'mock') {
    runApp(const _RefuseToStart());
    return;
  }
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: Banner(
        message: 'BÊN THỬ',
        // Bottom-left is the empty end of the side rail on a laptop window,
        // so the ribbon never covers the bell or a pinned action button.
        location: BannerLocation.bottomStart,
        color: Color(0xffB3261E),
        child: CivilTrustApp(verificationOnly: false),
      ),
    ),
  );
}

class _RefuseToStart extends StatelessWidget {
  const _RefuseToStart();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'Bản "Bên thử" chỉ chạy với IDENTITY_MODE=mock. '
            'Hãy build bằng tool/test_party/run.ps1.',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
