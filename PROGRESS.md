# PROGRESS.md

## Текущая задача — этап 1. Приложение и авторизация

Статус на 24.12.2026. Реализация подготовлена локально, сквозная проверка ожидает GitHub Actions и iPhone.

## Выполнено

- `App/AppDelegate.swift`, `project.yml` — минимальное Swift/UIKit-приложение для iPhone с iOS 16.0 и arm64. Добавлены вкладки Chat, DOT и Codex с состоянием интеграций, экран аккаунта, системные темы и OLED-режим.
- `App/ChatGPTAuth.swift`, `App/LoopbackSignIn.swift`, `App/OpenAIIdentity.swift` — публичный Sign in with ChatGPT для локальных проектов. Реализованы динамическая регистрация, системная OAuth-сессия, временный loopback callback, PKCE S256, state, проверка ID-токена по JWKS и проверка scopes для подписки. Keychain хранит регистрации и токены текущей сессии. Добавлены восстановление, обновление, выход с попыткой отзыва и ручная проверка доступа через каталог моделей.
- `.github/workflows/ipa.yml`, `TrollStore.entitlements` — Release-сборка на GitHub Actions с Xcode 16.4 и XcodeGen 2.44.1. Workflow проверяет архитектуру, целевую iOS, ad-hoc подпись и архив с `Payload/igpt.app`, загружает IPA как артефакт и прикладывает к релизу для тегов до трёх сегментов. Публикация настроена через GitHub Releases. В репозитории отсутствует сайт для GitHub Pages.
- `README.md` — инструкции по сборке, установке и проверке аккаунта.

## Проверки

- На Linux проверены синтаксис Swift через tree-sitter, workflow через actionlint, YAML, entitlements, скрипты Bash и правило тегов. Проверены контрольная сумма и путь бинарника в архиве XcodeGen.
- Документация описывает два разных потока. Для локальных персональных и open-source проектов задокументирован [динамический OAuth-клиент с HTTP callback на 127.0.0.1](https://developers.openai.com/siwc/token-sharing-open-source/sign-in) и доступом к подписке у подходящих аккаунтов. [Мобильный партнёрский поток](https://developers.openai.com/siwc/native-mobile) требует регистрации и проверки OAuth-клиента, HTTPS callback с Universal Link или серверный обмен. Для перехвата HTTPS callback через ASWebAuthenticationSession требуется iOS 17.4.
- Xcode и Actions в этой работе не запускались. IPA, установка через TrollStore, callback на iOS 16, Keychain, обновление, отзыв и запрос каталога с реальным аккаунтом остаются непроверенными.

## Блокеры

Изменения находятся локально. Для CI исходники должны быть доступны на GitHub. Для сквозного теста нужны iPhone с TrollStore и аккаунт ChatGPT с подходящим планом.

## Следующий шаг

Запустить workflow «Сборка IPA» после отправки изменений владельцем и пройти проверку по README на iPhone. Дальнейшие этапы пока не активны.
