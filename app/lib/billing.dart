import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:in_app_purchase/in_app_purchase.dart';
import 'package:in_app_purchase_android/billing_client_wrappers.dart' show ReplacementMode;
import 'package:in_app_purchase_android/in_app_purchase_android.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';
import 'main.dart';
import 'i18n.dart';

/// id подписок в Play Console (Монетизация → Подписки). Должны совпадать с сервером (функция billing).
/// Plus — только помесячно, Pro — месяц и год (−20%). Пробный период 7 дней — акция в Play Console.
const kPlayProducts = {'plus': 'kimaro_plus', 'pro': 'kimaro_pro'};

/// Вариант покупки: тариф + период. Цена и пробный период — из Google Play.
class PlayOption {
  PlayOption({required this.plan, required this.period, required this.base, this.trial});
  final String plan; // plus | pro
  final String period; // month | year
  final GooglePlayProductDetails base; // базовый план без акций — цена
  GooglePlayProductDetails? trial; // акция с бесплатным периодом, если юзеру она доступна

  String get price => base.price;
  bool get hasTrial => trial != null;
}

/// Состояние оплаты со стороны сервера (my_billing) + флаг «режим запуска».
class BillingState {
  const BillingState({
    this.plan = 'free',
    this.until,
    this.source = 'manual',
    this.launchMode = false,
    this.playProduct,
    this.playBasePlan,
    this.trial = false,
    this.autoRenewing,
    this.business,
  });
  final String plan;
  final DateTime? until;
  final String source;
  final bool launchMode;
  final String? playProduct;
  final String? playBasePlan;
  final bool trial;
  final bool? autoRenewing;
  final Map<String, dynamic>? business; // status, interval, directors, members, period_end, cancel_at_period_end

  bool get isBusiness => plan == 'business_director' || plan == 'business_member';

  /// Тариф, по которому юзер реально работает сейчас
  String get effective {
    final active = until == null || until!.isAfter(DateTime.now());
    if (plan != 'free' && active) return plan;
    return launchMode ? 'plus' : 'free';
  }
}

/// Оплата подписок через Google Play. Тариф включает только сервер — после проверки покупки у Google.
class Billing {
  Billing._();
  static final instance = Billing._();

  static bool get supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final _iap = InAppPurchase.instance;
  StreamSubscription<List<PurchaseDetails>>? _sub;
  bool available = false;
  bool _initDone = false;

  /// 'plus:month', 'pro:month', 'pro:year' -> вариант покупки
  final Map<String, PlayOption> options = {};

  /// productId -> активная покупка на этом телефоне (нужна для смены тарифа/периода)
  final Map<String, GooglePlayPurchaseDetails> owned = {};

  final message = ValueNotifier<String?>(null);
  final busy = ValueNotifier<bool>(false);

  /// Растёт, когда сервер поменял тариф — экраны перечитывают профиль
  final planVersion = ValueNotifier<int>(0);

  PlayOption? option(String plan, String period) => options['$plan:$period'];

  /// Состояние с сервера: тариф, срок, пробный период, Бизнес, режим запуска.
  static Future<BillingState> loadState() async {
    final results = await Future.wait([
      supa.rpc('my_billing').then<Object?>((v) => v, onError: (_) => null),
      supa.rpc('public_config').then<Object?>((v) => v, onError: (_) => null),
    ]);
    final b = results[0] is Map ? Map<String, dynamic>.from(results[0] as Map) : <String, dynamic>{};
    final c = results[1] is Map ? results[1] as Map : const {};
    final play = b['play'] is Map ? b['play'] as Map : null;
    return BillingState(
      plan: (b['plan'] as String?) ?? 'free',
      until: DateTime.tryParse((b['plan_until'] as String?) ?? ''),
      source: (b['source'] as String?) ?? 'manual',
      launchMode: c['launch_mode'] == true,
      playProduct: play?['product'] as String?,
      playBasePlan: play?['base_plan'] as String?,
      trial: play?['trial'] == true,
      autoRenewing: play?['auto_renewing'] as bool?,
      business: b['business'] is Map ? Map<String, dynamic>.from(b['business'] as Map) : null,
    );
  }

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
        final offer = p.productDetails.subscriptionOfferDetails?[p.subscriptionIndex ?? 0];
        if (plan == null || offer == null || offer.pricingPhases.isEmpty) continue;
        // Период — по последней (основной) фазе цены: P1Y — год, остальное — месяц
        final period = offer.pricingPhases.last.billingPeriod == 'P1Y' ? 'year' : 'month';
        if (plan == 'plus' && period == 'year') continue; // Plus только помесячно
        final key = '$plan:$period';
        final isTrial = offer.offerId != null && offer.pricingPhases.first.priceAmountMicros == 0;
        if (offer.offerId == null) {
          final old = options[key];
          options[key] = PlayOption(plan: plan, period: period, base: p, trial: old?.trial);
        } else if (isTrial) {
          // Google отдаёт только те акции, на которые юзер имеет право (пробный — один раз)
          final o = options[key];
          if (o != null) {
            o.trial = p;
          } else {
            options[key] = PlayOption(plan: plan, period: period, base: p, trial: p);
          }
        }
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

  /// «Восстановить покупки»: Google отдаёт покупки этого телефона, сервер их сверяет.
  Future<void> restore() async {
    if (!supported) return;
    busy.value = true;
    try {
      if (!_initDone) await init();
      await _iap.restorePurchases(applicationUserName: supa.auth.currentUser?.id);
      await sync();
      message.value = tr('Покупки проверены. Если подписка была — она уже на месте.');
    } catch (_) {
      message.value = tr('Не получилось связаться с Google Play. Попробуй чуть позже.');
    } finally {
      busy.value = false;
    }
  }

  /// Управление подпиской (отмена, смена карты) — в самом Google Play.
  Future<void> manage({String? productId}) async {
    final sku = productId == null ? '' : 'sku=${Uri.encodeComponent(productId)}&';
    final uri = Uri.parse('https://play.google.com/store/account/subscriptions?${sku}package=$kPackageName');
    await launchUrl(uri, mode: LaunchMode.externalApplication).catchError((_) => false);
  }

  Future<void> buy(String plan, {String period = 'month'}) async {
    final o = option(plan, period) ?? option(plan, 'month');
    final uid = supa.auth.currentUser?.id;
    if (o == null || uid == null) {
      message.value = tr('Google Play пока не отдал тарифы. Проверь интернет и зайди сюда ещё раз.');
      return;
    }
    final p = o.trial ?? o.base;
    // Уже есть подписка на этом телефоне — меняем её, а не покупаем вторую
    final same = owned[p.id];
    final other = owned.entries.where((e) => e.key != p.id).map((e) => e.value).firstOrNull;
    final old = same ?? other;
    final ReplacementMode mode;
    if (same != null) {
      mode = ReplacementMode.withTimeProration; // месяц ↔ год того же тарифа: остаток засчитывается
    } else if (plan == 'pro') {
      mode = ReplacementMode.chargeProratedPrice; // Plus → Pro: сразу, доплата за остаток
    } else {
      mode = ReplacementMode.deferred; // Pro → Plus: со следующего периода
    }
    final param = GooglePlayPurchaseParam(
      productDetails: p,
      applicationUserName: uid, // сервер сверяет: покупка сделана именно из этого аккаунта
      offerToken: p.offerToken,
      changeSubscriptionParam: old == null ? null : ChangeSubscriptionParam(oldPurchaseDetails: old, replacementMode: mode),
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

/// Бизнес — только на сайте, через Stripe.
class BusinessBilling {
  /// Цена места в месяц в долларах (витринные цены; списывает Stripe по своим ценам).
  static const directorUsd = 30.0;
  static const memberUsd = 15.0;
  static const yearDiscount = 0.2;

  static double total(int directors, int members, String period) {
    final month = directors * directorUsd + members * memberUsd;
    return period == 'year' ? month * 12 * (1 - yearDiscount) : month;
  }

  static Future<String?> _url(Map<String, dynamic> body) async {
    final res = await supa.functions.invoke('stripe', body: body).timeout(const Duration(seconds: 40));
    final d = res.data is Map ? res.data as Map : const {};
    return d['url'] as String?;
  }

  /// Открыть оплату Stripe. Возвращает код ошибки или null.
  static Future<String?> checkout({required int directors, required int members, required String period}) async {
    try {
      final url = await _url({'action': 'checkout', 'directors': directors, 'members': members, 'interval': period});
      if (url == null) return 'stripe';
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_self');
      return null;
    } on FunctionException catch (e) {
      return e.details is Map ? ((e.details as Map)['error'] as String? ?? 'stripe') : 'stripe';
    } catch (_) {
      return 'network';
    }
  }

  /// Изменить количество мест (доплата/возврат за остаток периода считает Stripe).
  static Future<String?> setSeats({required int directors, required int members}) async {
    try {
      await supa.functions.invoke('stripe', body: {'action': 'seats', 'directors': directors, 'members': members})
          .timeout(const Duration(seconds: 40));
      Billing.instance.planVersion.value++;
      return null;
    } on FunctionException catch (e) {
      return e.details is Map ? ((e.details as Map)['error'] as String? ?? 'stripe') : 'stripe';
    } catch (_) {
      return 'network';
    }
  }

  /// Кабинет Stripe: карта, счета, отмена.
  static Future<String?> portal() async {
    try {
      final url = await _url({'action': 'portal'});
      if (url == null) return 'stripe';
      await launchUrl(Uri.parse(url), webOnlyWindowName: '_self');
      return null;
    } on FunctionException catch (e) {
      return e.details is Map ? ((e.details as Map)['error'] as String? ?? 'stripe') : 'stripe';
    } catch (_) {
      return 'network';
    }
  }
}
