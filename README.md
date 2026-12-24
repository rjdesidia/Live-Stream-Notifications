# Live Stream Notifications 0.6

An OBS Lua script for Telegram live-stream announcements. Based on rjdesidia/Live-Stream-Notifications (MIT).

## What's new

- Visual, Word-like message editor on Windows: bold, italic, underline, links and copyable monospace text.
- Standard Unicode emoji picker with 96 color previews. Telegram displays emoji using its own client rendering.
- Three announcement media modes: local picture/GIF, no media, or one random program-output screenshot 5–20 seconds after streaming starts (OBS 29+). The screenshot is saved in OBS's normal screenshot directory. Stopping early cancels pending capture; if capture fails, the announcement falls back to text.
- Optional category and stream title above the announcement. Automatic Twitch uses only a public channel login (DecAPI may cache for 3 minutes); YouTube, Kick and any other OBS service are supported with manual metadata fields. These other platforms do not have automatic metadata integration in this release. Failed lookups omit the unavailable field.
- Delete the original announcement when the stream stops, if enabled. A transient failure triggers one delayed retry for the same message only; an already absent message is treated as deleted. Unconfirmed deletion is reported in the OBS script log.

## Install

1. Create a Telegram bot through BotFather, and add it as a channel admin with posting and, if required, deletion permissions.
2. In OBS, open Tools > Scripts and add `Live-Stream-Notifications 0.6.lua`.
3. Enter your own bot token and channel ID or @username. Enable start/end notifications as needed. Never share OBS settings or your bot token.
4. Open the message editor, select text and use the formatting buttons. Select optional media and enable deletion or category if desired.
5. The test start/end buttons send real Telegram messages. The metadata check and local OBS screenshot preview do not send anything. The screenshot preview is available only outside a stream.

Windows uses the built-in PowerShell/WPF editor; no separate GUI application is needed. Other platforms use the HTML text fields. Telegram limits captions to 1024 characters and ordinary messages to 4096 characters. The script runs a local temporary PowerShell editor with a process-scoped execution-policy override; it does not change Windows policy. The script makes HTTP requests to api.telegram.org and (only in automatic Twitch mode when metadata is enabled or manually checked) decapi.me. It contains no personal credentials or channel settings.

## Credits and license

Original author: [RJDesidia](https://t.me/RJdesidia_Stream). Version 0.6 improvements: [Vs_Ky](https://t.me/ImVs_Ky).

Lua and editor code: MIT (original copyright/license preserved). Color emoji previews are derived from Twitter Twemoji 14.0.2 artwork, licensed under CC BY 4.0, resized and reduced to a local PNG sprite. Source: https://github.com/twitter/twemoji/tree/v14.0.2/assets/72x72. License: https://creativecommons.org/licenses/by/4.0/.

## Upgrade from 0.0.5

Back up the old Lua file. To preserve your existing settings, replace its contents at the existing script path with the 0.6 source and reload it in OBS. Alternatively, add the new file and configure it again; remove the previous script entry to avoid duplicate announcements. Do not share the OBS configuration file.

The interface is currently in Russian. Existing announcements are disabled by default on fresh installation. curl (curl.exe on Windows) is required for HTTP requests. Platform colors are ordinary Unicode markers, not custom Telegram brand logos. Title appears first, followed by a blank line and the labeled category.

## Testing

Run `lua test_notifications.lua` from the repository root with Lua 5.1 or LuaJIT. This test simulates OBS events and Telegram responses; it does not send anything to Telegram.

The Windows OBS Lua runtime and WPF editor were tested with mock Telegram requests; actual Twitch category/title lookup and a local OBS program-output screenshot were verified. The contributor's existing live Telegram channel also displayed the GIF and Twitch metadata. macOS/Linux HTML fallback and live YouTube/Kick metadata integration have not been independently tested; metadata for non-Twitch platforms is manual.

## Support the developers ❤️

If you enjoy this script, you can support the developers by following and subscribing to their channels.

**RJDesidia** — [Twitch](https://www.twitch.tv/rjdesidia) · [Telegram](https://t.me/RJdesidia_Stream) · [YouTube](https://www.youtube.com/@RJDesidia)

**Vs_Ky** — [Twitch](https://www.twitch.tv/vs_ky) · [Telegram](https://t.me/ImVs_Ky) · [YouTube](https://www.youtube.com/@Vs_Ky)


---

# Live Stream Notifications 0.6 — Русский

Скрипт OBS Studio для автоматических анонсов в Telegram при начале и завершении эфира.

## Что нового
- Визуальный редактор текста для Windows: жирный, курсив, подчёркивание, ссылки и копируемый моноширинный текст без ручного HTML; переносы строк и счётчик символов.
- Панель из 96 стандартных эмодзи и цветные обозначения Twitch, YouTube, Kick (не кастомные логотипы Telegram).
- Три режима медиа: собственная картинка/GIF, случайный кадр текущего выхода OBS через 5–20 секунд после старта или текст без вложения. При сбое кадра отправляется текст.
- Независимые настройки названия стрима и категории: название выше категории с отступом, категория с подписью «Категория:». Автоматические данные Twitch по публичному нику; для YouTube, Kick и других площадок ввод вручную.
- Автоматическое удаление анонса после остановки стрима и опциональное сообщение о завершении. При временной ошибке выполняется одна отложенная попытка удаления того же сообщения; если анонса уже нет, это считается успехом. Неподтверждённое удаление отмечается в журнале скрипта OBS.
- Проверка метаданных и локального кадра без отправки поста в Telegram.

## Установка
1. Создайте бота через [@BotFather](https://t.me/BotFather), команда /newbot.
2. Добавьте бота администратором в Telegram-канал, разрешите публиковать сообщения и при необходимости удалять их.
3. В OBS: Сервис → Скрипты → «+», выберите Live-Stream-Notifications 0.6.lua.
4. Введите токен и ID канала или @username. Не передавайте никому токен или настройки OBS.
5. Включите анонс начала, при необходимости удаление и анонс окончания.
6. Откройте редактор, выделите и оформите текст, сохраните его. Выберите режим медиа и при необходимости файл.
7. Включите название и/или категорию, укажите ник Twitch либо введите данные вручную.
8. Кнопки проверки данных и кадра не публикуют сообщений; «Тест начала» и «Тест окончания» отправляют настоящие посты.

**Обновление с 0.0.5:** сначала сохраните резервную копию. Чтобы сохранить параметры существующего скрипта, замените содержимое файла по его текущему пути кодом 0.6, затем перезагрузите его в OBS. Если добавляете новый файл отдельной записью, настройте его заново и удалите старую запись из списка, чтобы избежать дублей.

Случайный кадр требует OBS 29+, сохраняется в обычную директорию снимков OBS. В Windows редактор работает через встроенный PowerShell/WPF; на других ОС предусмотрены HTML-поля. Для HTTP-запросов требуется curl (curl.exe в Windows). Категория и название Twitch получаются через DecAPI, возможна задержка до трёх минут. При недоступности метаданных анонс публикуется без соответствующего поля. Код не публикует ничего сам по себе, пока пользователь не настроит и не включит уведомления.

## Поддержка разработчиков ❤️

Если вам понравился скрипт, поддержите разработчиков подпиской на их каналы:

**RJDesidia** (автор оригинала): [Twitch](https://www.twitch.tv/rjdesidia) · [Telegram](https://t.me/RJdesidia_Stream) · [YouTube](https://www.youtube.com/@RJDesidia)

**Vs_Ky** (доработка 0.6): [Twitch](https://www.twitch.tv/vs_ky) · [Telegram](https://t.me/ImVs_Ky) · [YouTube](https://www.youtube.com/@Vs_Ky)
