# wariguai_flutter

Bibliothèque officielle **Wariguai** pour **Flutter** (Android / iOS) et **Dart** (serveur).  
API officielle : `https://api.wariguai.com/api/v1` · Documentation : https://developpeur.wariguai.com/docs#flutter

## Règle de sécurité indispensable sur mobile

Ne mettez **jamais** votre clé secrète `sk_live_…` dans une application Flutter (un APK/IPA peut être décompilé).

- **Dans votre appli Flutter** : utilisez `WariguaiMobile` qui appelle votre serveur, récupère `checkout_url` et ouvre la page de paiement sécurisée.
- **Sur votre serveur** (Node.js, PHP, Python, Dart Frog, Java, Go…) : créez les paiements (Payin), lancez les retraits (Payout) et vérifiez les webhooks signés avec votre clé secrète.

## Exemple rapide (Flutter)

```dart
import 'package:url_launcher/url_launcher.dart';
import 'package:wariguai_flutter/wariguai.dart';

final wg = WariguaiMobile(backendUrl: 'https://api.maboutique.bf');

// 1. Lancer un paiement (Payin) via votre backend
final session = await wg.startPayment(
  amount: 5000,
  reference: 'CMD-1001',
  returnUrl: 'maboutique://paiement/retour',
);

// 2. Ouvrir la page de paiement Wariguai dans le navigateur intégré
await launchUrl(Uri.parse(session.checkoutUrl), mode: LaunchMode.inAppBrowserView);

// 3. Au retour dans l'application, vérifier la confirmation côté backend
final estPaye = await wg.isPaid(session.paymentId);
```

## Exemple serveur Dart (Payin + Payout + SMS)

```dart
final client = WariguaiServer(Platform.environment['WARIGUAI_SECRET_KEY']!);

// Payin (encaissement)
final payin = await client.createPayment({
  'amount': 5000,
  'reference': 'CMD-1001',
  'return_url': 'https://maboutique.bf/merci',
});

// Payout (retrait / versement sortant)
final payout = await client.createPayout({
  'channel': 'ORANGE_MONEY',
  'number': '76123456',
  'amount': 25000,
  'reference': 'VERS-01',
});

// API SMS
await client.sendSms({
  'to': '+22670123456',
  'message': 'Votre paiement de 5 000 F est confirme.',
});
```
