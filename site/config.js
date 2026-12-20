/*
  تنظیمات اتصال سایت «هم قدم با ولی» به Supabase

  این دو مقدار را از داشبورد Supabase بردارید:
  Project Settings (آیکن چرخ‌دنده) → API Keys / API
  - SUPABASE_URL: همان آدرس Project URL (مثلاً https://abcdefgh.supabase.co)
  - SUPABASE_ANON_KEY: کلید anon / publishable (کلید عمومی سایت)

  توجه: این کلید عمومی است و برای مرورگر ساخته شده؛ امنیت داده‌ها با
  فایل supabase/schema.sql (توابع و دسترسی‌های جدول‌ها) تأمین می‌شود.
  کلید secret یا service_role را هرگز اینجا نگذارید.
*/
window.HAM_GHADAM_CONFIG = {
  SUPABASE_URL: 'https://th9bba00f3tg7ymctpou.baas.arianet.app',
  SUPABASE_ANON_KEY: 'eyJhbGciOiJFUzI1NiIsImtpZCI6ImtfYzFkZjMwNjliNWRlODQ2YyIsInR5cCI6IkpXVCJ9.eyJleHAiOjIxMTMwNzUxNzUsImlhdCI6MTc5NzcxNTE3NSwiaXNzIjoiaHR0cHM6Ly90aDliYmEwMGYzdGc3eW1jdHBvdS5iYWFzLmFyaWFuZXQuYXBwL2F1dGgvdjEiLCJyZWYiOiJ0aDliYmEwMGYzdGc3eW1jdHBvdSIsInJvbGUiOiJhbm9uIn0.oNgn2qb-6fnJcHCq2ocO8eRbuGWW5-iDdJDuosXYC1DXlGSEL04-pNZsNrT6dM5KelL6WSGWQHWT6TruWTCVHA'
};
