import 'package:flutter/material.dart';

import 'player_page.dart';
import 'player_page_route.dart';

Future<void> openPlayerPage(
  BuildContext context, {
  bool localWorkspace = false,
}) => Navigator.of(context, rootNavigator: true).push(
  PlayerPageRoute(
    reduceMotion: MediaQuery.disableAnimationsOf(context),
    builder: (_) => PlayerPage(localWorkspace: localWorkspace),
  ),
);
