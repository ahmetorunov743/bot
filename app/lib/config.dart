// Публичные ключи Supabase — их можно держать в приложении, доступ режут RLS-политики.
// Ключ Anthropic сюда НЕ кладём никогда: он живёт только в секретах сервера.
const supabaseUrl = 'https://sxgicmerscqclddkvtpd.supabase.co';
const supabaseAnonKey =
    'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InN4Z2ljbWVyc2NxY2xkZGt2dHBkIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA4NzQ3MDksImV4cCI6MjEwNjQ1MDcwOX0.hbW0mA-pbSHd9aRDuNxOLxDwn1aybjlyLc3m0mUnn18';

// Версия, которая показывается внизу настроек
const appVersion = '0.7.5';
// Номер сборки — ДОЛЖЕН совпадать с цифрой после + в pubspec.yaml (по нему проверка обновлений)
const appBuild = 24;
const appChannel = 'Beta';
const legalDate = '20.12.2026';

// id приложения в Google Play (для ссылки «Управлять подпиской»)
const kPackageName = 'com.orvena.kimaro';
