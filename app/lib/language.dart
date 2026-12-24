import 'dart:async';

import 'package:async_redux/async_redux.dart';
import 'package:business/redux/app_state.dart';
import 'package:flutter/widgets.dart';
import 'package:localization/localization.dart';

/// Loads the words of a newly chosen language before any connector asks for
/// them.
///
/// A connector picks its words in `fromStore`, through `S.current`, and that
/// runs on the state change itself — a frame before `MaterialApp` sees the new
/// locale and loads it. The view-model came out in the old language, equal to
/// the one before, and the screen kept its words until something else changed.
///
/// Call it before `runApp`: listeners are told in the order they subscribed.
StreamSubscription<String> loadWordsAhead(Store<AppState> store) => store
    .onChange
    .map((state) => SelectLanguage(state).locale)
    .distinct()
    .listen((locale) => unawaited(S.load(Locale(locale))));
