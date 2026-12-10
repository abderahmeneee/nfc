# محفظة NFC (Flutter + Supabase)

1. أنشئ مشروعًا في supabase.com، ثم شغّل supabase/schema.sql في SQL Editor.
2. للاختبار: Authentication > Providers > Email، وأوقف "Confirm email".
3. من Project Settings > API انسخ Project URL وanon public key.
4. في مستودع GitHub (Settings > Secrets and variables > Actions) أضف سرّين: SUPABASE_URL وSUPABASE_ANON_KEY.
5. ارفع الملفات إلى المستودع. ملف .github/workflows/build.yml أنشئه من Add file > Create new file واكتب المسار كاملًا.
6. من تبويب Actions حمّل nfc-wallet-apk وثبّت الملف على أندرويد.
7. اشحن رصيدًا للاختبار بالاستعلام الموجود آخر schema.sql.
