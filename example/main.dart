import 'package:wariguai_flutter/wariguai.dart';

/// Exemple minimal d'intégration Wariguai (Flutter mobile + Dart serveur).
Future<void> main() async {
  // 1. Dans l'application Flutter (sans clé secrète — passe par votre backend) :
  final mobile = WariguaiMobile(backendUrl: 'https://api.maboutique.bf');
  final session = await mobile.startPayment(
    amount: 5000,
    reference: 'CMD-1001',
    returnUrl: 'maboutique://paiement/retour',
  );
  print('Ouvrir dans le navigateur intégré : ${session.checkoutUrl}');

  // 2. Sur un serveur Dart (Dart Frog / Shelf / Serverpod) :
  // final server = WariguaiServer(Platform.environment['WARIGUAI_SECRET_KEY']!);
  // final payout = await server.createPayout({
  //   'channel': 'ORANGE_MONEY',
  //   'number': '76123456',
  //   'amount': 25000,
  //   'reference': 'VERSEMENT-01',
  // });
}
