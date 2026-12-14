import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart' show ReplacementMode;
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'main.dart';
import 'i18n.dart';

/// id подписок в Play Console (Монетизация → Подписки). Должны совпадать с сервером (функция billing).
const kPlayProducts = {'plus': 'kimaro_plus', 'pro': 'kimaro_pro'};

/// Оплата подписок через Google Play. Тариф включает только сервер — после проверки покупки у Google.
class Billing {
  Billing._();
  static final instance = Billing._();

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  bool available = false;
  bool _initDone = false;

  /// plan -> товар (цена в валюте юзера)
  final Map<String, GooglePlayProductDetails> products = {};

  /// productId -> активная покупка на этом телефоне (нужна для перехода Plus ↔ Pro)
  final Map<String, GooglePlayPurchaseDetails> owned = {};

  /// Сообщения для экрана подписки
  final message = ValueNotifier<String?>(null);
  final busy = ValueNotifier<bool>(false);

  /// Растёт, когда сервер поменял тариф — экраны перечитывают профиль
  final planVersion = ValueNotifier<int>(0);

  Future<void> init() async {
    if (!supported || _initDone) return;
    _initDone = true;
    _sub = _iap.purchaseStream.listen(_onPurchases, onError: (_) {});
    try {
      available = await _iap.isAvailable();
      if (!available) return;
      final r = await _iap.queryProductDetails(kPlayProducts.values.toSet());
      for (final p in r.productDetails.whereType<GooglePlayProductDetails>()) {
        final plan = kPlayProducts.entries.where((e) => e.value == p.id).map((e) => e.key).firstOrNull;
        if (plan == null) continue;
        // Берём базовый план без акций; если есть только акции — первую
        final offer = p.productDetails.subscriptionOfferDetails?[p.subscriptionIndex ?? 0];
        if (!products.containsKey(plan) || offer?.offerId == null) products[plan] = p;
      }
      await _iap.restorePurchases(applicationUserName: supa.auth.currentUser?.id);
    } catch (_) {
      available = false;
    }
  }

  /// Проверить у сервера продления/отмены (на старте и при открытии подписки)
  Future<void> sync() async {
    if (supa.auth.currentUser == null) return;
    try {
      await supa.functions.invoke('billing', body: {'action': 'sync'}).timeout(const Duration(seconds: 30));
      planVersion.value++;
    } catch (_) {}
  }

  Future<void> buy(String plan) async {
    final p = products[plan];
    final uid = supa.auth.currentUser?.id;
    if (p == null || uid == null) {
      message.value = tr('Google Play пока не отдал тарифы. Проверь интернет и зайди сюда ещё раз.');
      return;
    }
    // Уже есть другой тариф на этом телефоне — меняем, а не покупаем второй
    final other = owned.entries.where((e) => e.key != p.id).map((e) => e.value).firstOrNull;
    final param = GooglePlayPurchaseParam(
      productDetails: p,
      applicationUserName: uid, // сервер сверяет: покупка сделана именно из этого аккаунта
      offerToken: p.offerToken,
      changeSubscriptionParam: other == null
          ? null
          : ChangeSubscriptionParam(
              oldPurchaseDetails: other,
              replacementMode: plan == 'pro' ? ReplacementMode.chargeProratedPrice : ReplacementMode.deferred,
            ),
    );
    message.value = null;
    try {
      busy.value = true;
      await _iap.buyNonConsumable(purchaseParam: param);
    } catch (_) {
      busy.value = false;
      message.value = tr('Не получилось открыть оплату Google Play. Попробуй ещё раз.');
    }
  }

  Future<void> _onPurchases(List<PurchaseDetails> list) async {
    for (final pd in list) {
      switch (pd.status) {
        case PurchaseStatus.pending:
          busy.value = true;
          message.value = tr('Ждём подтверждения оплаты от Google…');
        case PurchaseStatus.canceled:
          busy.value = false;
        case PurchaseStatus.error:
          busy.value = false;
          message.value = tr('Оплата не прошла. Деньги не списаны — попробуй ещё раз.');
        case PurchaseStatus.purchased:
        case PurchaseStatus.restored:
          if (pd is GooglePlayPurchaseDetails) owned[pd.productID] = pd;
          await _verify(pd, fresh: pd.status == PurchaseStatus.purchased);
      }
      if (pd.pendingCompletePurchase && pd.status != PurchaseStatus.purchased && pd.status != PurchaseStatus.restored) {
        await _iap.completePurchase(pd).catchError((_) {});
      }
    }
  }

  Future<void> _verify(PurchaseDetails pd, {required bool fresh}) async {
    try {
      final res = await supa.functions
          .invoke('billing', body: {'action': 'verify', 'token': pd.verificationData.serverVerificationData})
          .timeout(const Duration(seconds: 40));
      final data = res.data is Map ? res.data as Map : const {};
      // Подтверждаем Google только после проверки на сервере (иначе через 3 дня деньги вернутся)
      if (pd.pendingCompletePurchase) await _iap.completePurchase(pd).catchError((_) {});
      planVersion.value++;
      if (fresh) {
        message.value = data['ok'] == true
            ? tr('Красава! Подписка {0} включена 🔥', [data['plan'] == 'pro' ? 'Pro' : 'Plus'])
            : tr('Google ещё обрабатывает оплату. Тариф включится сам, как только она пройдёт.');
      }
    } on FunctionException catch (e) {
      final code = e.details is Map ? (e.details as Map)['error'] : null;
      if (fresh || code == 'taken') {
        message.value = code == 'taken'
            ? tr('Эта подписка оформлена на другой аккаунт Кореша. Зайди в тот аккаунт.')
            : code == 'not_configured'
                ? tr('Оплата на сервере ещё настраивается. Деньги не потеряются — тариф включится, как только допилим. Напиши в техподдержку.')
                : tr('Не смог проверить оплату. Зайди сюда чуть позже — тариф подтянется сам.');
      }
    } catch (_) {
      if (fresh) message.value = tr('Нет связи с сервером. Зайди сюда чуть позже — тариф подтянется сам.');
    } finally {
      if (fresh) busy.value = false;
    }
  }

  void dispose() => _sub?.cancel();
}
