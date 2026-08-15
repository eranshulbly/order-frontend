package com.ebco.order_frontend

import io.flutter.embedding.android.FlutterActivity

// Deliberately bare.
//
// This briefly hosted a MethodChannel that handed queued photo uploads to
// WorkManager, so they could be sent with the app closed. It crashed the app on
// launch before Dart ever started — no Flutter error handler could see it, and
// the only symptom was "OrderHub keeps stopping".
//
// Reverted rather than debugged blind: background upload is an optimisation, not
// a requirement. The outbox still drains on launch, whenever connectivity
// returns, and at check-out — which is every dealer visit — so nothing is lost
// except a shorter delay in the one case where the rep never reopens the app.
//
// If it is picked up again it needs a physical device to develop against, and
// the suspects are the androidx.work/okhttp dependencies, R8 stripping them, or
// the SystemForegroundService manifest merge.
class MainActivity : FlutterActivity()
