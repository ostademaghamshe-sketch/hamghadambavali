// send-otp — ساخت کد تأیید پیامکی و ارسال آن با وب‌سرویس پیامک آریانت (ثبت‌نام و بازیابی رمز)
//
// پیش‌نیازها در پنل آریانت:
//   1) Functions ← تنظیمات: «کلید service_role در دسترس توابع» روشن باشد.
//   2) schema.sql (شامل جدول otp_codes و تابع otp_request) در SQL Editor اجرا شده باشد.
//   3) در Functions ← Secrets این مقدارها گذاشته شوند:
//        HAMGHADAM_BAAS_URL              = آدرس پروژهٔ BaaS (مثلاً https://xxxx.baas.arianet.app)  [الزامی]
//        HAMGHADAM_BAAS_SERVICE_ROLE_KEY = کلید service_role پروژهٔ BaaS  [الزامی]
//        HAMGHADAM_SMS_TOKEN             = توکن شخصی وب‌سرویس پیامک آریانت (با scope sms:messages:write)  [الزامی]
//        HAMGHADAM_SMS_TEMPLATE          = نام قالب تأییدشده (مثلاً otp-hamghadam)  [الزامی]
//        HAMGHADAM_SMS_LINE              = شماره خط ارسال (مثلاً 300074360)  [اختیاری؛ اگر نگذارید خط پیش‌فرض حساب استفاده می‌شود]
//
// ورودی از مرورگر: { "purpose": "register" | "reset", "phone": "09xxxxxxxxx" }
// خروجی: HTTP 200 با { "ok": true } یا { "ok": false, "error": "<کد خطا>" }
// کد خطاها: invalid_phone, invalid_purpose, phone_taken, phone_not_found,
//            otp_cooldown, otp_rate_limited, otp_unavailable

declare const Deno: any;

const SMS_API_BASE = 'https://api.ariaservice.net/sms/v1';

const RPC_ERRORS = [
  'invalid_phone',
  'invalid_purpose',
  'phone_taken',
  'phone_not_found',
  'otp_cooldown',
  'otp_rate_limited'
];

function fail(error: string, status = 200): Response {
  return Response.json({ ok: false, error }, { status });
}

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== 'POST') return fail('otp_unavailable', 405);

  let body: any = null;
  try {
    body = await req.json();
  } catch (_e) {
    return fail('otp_unavailable');
  }

  const purpose = String(body?.purpose ?? '').trim().toLowerCase();
  const phone = String(body?.phone ?? '').trim();
  if (!phone) return fail('invalid_phone');
  if (purpose !== 'register' && purpose !== 'reset') return fail('invalid_purpose');

  const url = String(Deno.env.get('HAMGHADAM_BAAS_URL') ?? '').replace(/\/+$/, '');
  const serviceKey = String(Deno.env.get('HAMGHADAM_BAAS_SERVICE_ROLE_KEY') ?? '').trim();
  if (!url || !serviceKey) {
    console.error('send-otp: HAMGHADAM_BAAS_URL یا HAMGHADAM_BAAS_SERVICE_ROLE_KEY در دسترس نیست');
    return fail('otp_unavailable');
  }

  const smsToken = String(Deno.env.get('HAMGHADAM_SMS_TOKEN') ?? '').trim();
  const template = String(Deno.env.get('HAMGHADAM_SMS_TEMPLATE') ?? '').trim();
  const fromLine = String(Deno.env.get('HAMGHADAM_SMS_LINE') ?? '').trim();
  if (!smsToken || !template) {
    console.error('send-otp: HAMGHADAM_SMS_TOKEN یا HAMGHADAM_SMS_TEMPLATE در دسترس نیست');
    return fail('otp_unavailable');
  }

  // ۱) ساخت کد و ثبت آن در پایگاه‌داده (فقط با کلید service_role)
  let rpcRes: Response;
  try {
    rpcRes = await fetch(url + '/rest/v1/rpc/otp_request', {
      method: 'POST',
      headers: {
        'apikey': serviceKey,
        'Authorization': 'Bearer ' + serviceKey,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify({ p_phone: phone, p_purpose: purpose })
    });
  } catch (e) {
    console.error('send-otp: خطای شبکه در otp_request', e);
    return fail('otp_unavailable');
  }

  const raw = await rpcRes.text();
  let data: any = null;
  try {
    data = raw ? JSON.parse(raw) : null;
  } catch (_e) {
    data = null;
  }

  if (!rpcRes.ok) {
    const code = String(data?.message ?? data?.error ?? '');
    console.error('send-otp: otp_request خطا داد', rpcRes.status, code);
    if (RPC_ERRORS.indexOf(code) !== -1) return fail(code);
    return fail('otp_unavailable');
  }

  const otpPhone = String(data?.phone ?? phone);
  const code = String(data?.code ?? '');
  if (!/^[0-9]{5}$/.test(code)) {
    console.error('send-otp: پاسخ otp_request کد معتبر نداشت');
    return fail('otp_unavailable');
  }

  // ۲) ارسال پیامک با وب‌سرویس پیامک آریانت (فقط از سمت سرور؛ توکن در سایت نیست)
  try {
    const payload: any = {
      receptor: otpPhone,
      template: template,
      tokens: { code: code }
    };
    if (fromLine) payload.from = fromLine;

    const smsRes = await fetch(SMS_API_BASE + '/verify/lookup', {
      method: 'POST',
      headers: {
        'Authorization': 'Bearer ' + smsToken,
        'Content-Type': 'application/json'
      },
      body: JSON.stringify(payload)
    });

    const smsRaw = await smsRes.text();
    let smsData: any = null;
    try {
      smsData = smsRaw ? JSON.parse(smsRaw) : null;
    } catch (_e) {
      smsData = null;
    }

    if (!smsRes.ok) {
      console.error(
        'send-otp: ارسال پیامک انجام نشد',
        smsRes.status,
        smsData?.code ?? '',
        smsData?.message ?? smsRaw.slice(0, 300)
      );
      return fail('otp_unavailable');
    }

    console.log('send-otp: پیامک قالبی در صف ارسال', smsData?.message_id ?? smsData?.id ?? '');
    return Response.json({ ok: true });
  } catch (e: any) {
    console.error('send-otp: خطای شبکه در ارسال پیامک', e?.message ?? e);
    return fail('otp_unavailable');
  }
});