import 'package:flutter/material.dart';

import '../../core/services/billing/entitlements.dart' show PlusFeature;
import 'paywall_sheet.dart';

/// Mène à l'abonnement : le panneau dit ce qui est fermé et où s'abonner. On
/// n'achète jamais dans l'application (décision du 02/01/2027). [feature] : la
/// fonctionnalité demandée, pour le titre du panneau.
Future<void> openPlusOffer(BuildContext context, {PlusFeature? feature}) =>
    showPaywall(context, feature);
