// send-otp — ساخت کد تأیید پیامکی و ارسال آن با SMS.ir (ثبت‌نام و بازیابی رمز)
//
// پیش‌نیازها در پنل آریانت:
//   1) Functions ← تنظیمات: «کلید service_role در دسترس توابع» روشن باشد.
//   2) schema.sql (شامل جدول otp_codes و تابع otp_request) در SQL Editor اجرا شده باشد.
//   3) در Functions ← Secrets این مقدارها گذاشته شوند:
//        SMSIR_API_KEY      = کلید وب سرویس SMS.ir (الزامی)
//        SMSIR_LINE_NUMBER  = شماره خط ارسال SMS.ir برای پیامک معمولی (مثل 30004505000017)
//        SMSIR_TEMPLATE_ID  = شناسه قالب «ارسال سریع» SMS.ir (اختیاری)
//      اگر SMSIR_TEMPLATE_ID بگذارید، پیامک با قالب فرستاده می‌شود (به شماره‌های لیست سیاه هم می‌رسد).
//      وگرنه با SMSIR_LINE_NUMBER پیامک معمولی فرستاده می‌شود.
//      متغیر اختیاری SMSIR_TEMPLATE_PARAM نام پارامتر قالب است (پیش‌فرض: CODE).
//
// ورودی از مرورگر: { "purpose": "register" | "reset", "phone": "09xxxxxxxxx" }
// خروجی: HTTP 200 با { "ok": true } یا { "ok": false, "error": "<کد خطا>" }
// کد خطاها: invalid_phone, invalid_purpose, phone_taken, phone_not_found,
//            otp_cooldown, otp_rate_limited, otp_unavailable

declare const Deno: any;

const SMS_URL = 'https://api.sms.ir/v1/send';
const SMS_TEXT = 'کد تایید شما برای هم قدم با ولی: ';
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

  const url = String(Deno.env.get('ARIANET_BAAS_URL') ?? '').replace(/\/+$/, '');
  const serviceKey = String(Deno.env.get('ARIANET_BAAS_SERVICE_ROLE_KEY') ?? '');
  if (!url || !serviceKey) {
    console.error('send-otp: ARIANET_BAAS_URL یا ARIANET_BAAS_SERVICE_ROLE_KEY در دسترس نیست');
    return fail('otp_unavailable');
  }

  const apiKey = String(Deno.env.get('SMSIR_API_KEY') ?? '').trim();
  const lineNumber = String(Deno.env.get('SMSIR_LINE_NUMBER') ?? '').trim();
  const templateId = String(Deno.env.get('SMSIR_TEMPLATE_ID') ?? '').trim();
  const templateParam = String(Deno.env.get('SMSIR_TEMPLATE_PARAM') ?? '').trim() || 'CODE';
  const useTemplate = templateId.length > 0;
  if (!apiKey || (!useTemplate && !/^[0-9]+$/.test(lineNumber))) {
    console.error('send-otp: SMSIR_API_KEY یا SMSIR_LINE_NUMBER (یا SMSIR_TEMPLATE_ID) در دسترس نیست');
    return fail('otp_unavailable');
  }
  if (useTemplate && !/^[0-9]+$/.test(templateId)) {
    console.error('send-otp: SMSIR_TEMPLATE_ID معتبر نیست');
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

  // ۲) ارسال پیامک با SMS.ir (فقط از سمت سرور؛ کلید API در سایت نیست)
  try {
    const payload = useTemplate
      ? {
          mobile: otpPhone,
          templateId: Number(templateId),
          parameters: [{ name: templateParam, value: code }]
        }
      : {
          lineNumber: Number(lineNumber),
          messageText: SMS_TEXT + code,
          mobiles: [otpPhone]
        };

    const smsRes = await fetch(SMS_URL + (useTemplate ? '/verify' : '/bulk'), {
      method: 'POST',
      headers: {
        'X-API-KEY': apiKey,
        'Accept': 'application/json',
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

    if (!smsRes.ok || !smsData || Number(smsData.status) !== 1) {
      console.error(
        'send-otp: ارسال پیامک انجام نشد',
        smsRes.status,
        smsData?.status ?? '',
        smsData?.message ?? smsRaw.slice(0, 300)
      );
      return fail('otp_unavailable');
    }

    if (!useTemplate) {
      const ids = smsData?.data?.messageIds;
      if (Array.isArray(ids) && ids.length > 0 && Number(ids[0]) === 0) {
        console.error('send-otp: شماره در لیست سیاه SMS.ir است');
        return fail('otp_unavailable');
      }
      console.log('send-otp: پیامک معمولی در صف ارسال', smsData?.data?.packId ?? '', ids?.[0] ?? '');
    } else {
      console.log('send-otp: پیامک قالبی در صف ارسال', smsData?.data?.messageId ?? '');
    }
    return Response.json({ ok: true });
  } catch (e: any) {
    console.error('send-otp: خطای شبکه در ارسال پیامک', e?.message ?? e);
    return fail('otp_unavailable');
  }
});
