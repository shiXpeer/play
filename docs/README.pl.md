# Shixpeer Play

[English](../README.md) · [Українська](README.uk.md) · Polski

**Klawisze multimedialne sterują odtwarzaczem, który wybierasz.**

Słuchasz muzyki, a po chwili w karcie przeglądarki rusza film. Następne naciśnięcie Play/Pause może zadziałać właśnie w tej karcie. Shixpeer Play pozwala wybrać aplikację, do której trafiają polecenia Play/Pause, Wstecz i Dalej. Na początek wybrane jest Apple Music.

[Pobierz na Apple Silicon](https://github.com/shiXpeer/play/releases/latest/download/Shixpeer-Play-arm64.zip) · [Pobierz na Intel](https://github.com/shiXpeer/play/releases/latest/download/Shixpeer-Play-x86_64.zip)

Wymagany macOS 14 lub nowszy. Obie wersje są podpisane i poświadczone przez Apple. Rozpakuj archiwum, przenieś **Shixpeer Play.app** do folderu **Aplikacje** i uruchom. Ikona pojawi się na pasku menu.

## Odtwarzacz pod ręką

Kliknij ikonę na pasku menu, żeby zobaczyć utwór, sterować odtwarzaniem albo zmienić odtwarzacz. Opcjonalny baner pokazuje tytuł, wykonawcę, okładkę i długość utworu, jeśli odtwarzacz udostępnia te dane.

![Miniodtwarzacz pod paskiem menu macOS z przykładowym utworem](screenshots/mini-player.png)

## Ustaw raz

Otwórz ustawienia ikoną koła zębatego. Dodaj aplikację przez **Find Installed Players** lub **Add App…**, a potem wybierz ją z listy. Gdy obsługiwany odtwarzacz jest zamknięty, Play/Pause może go otworzyć i wznowić odtwarzanie, jeśli ma utwór w kolejce.

To mała, natywna aplikacja, która czeka na naciśnięcie klawisza. Nie odpytuje odtwarzaczy w tle. Obsługa klawiszy nie wymaga uprawnień Accessibility, Input Monitoring ani System & App Protection Override. Przy pierwszym sterowaniu Apple Music, Spotify lub VLC macOS może poprosić o dostęp **Automation**.

![Ustawienia z przykładową listą odtwarzaczy](screenshots/settings-desktop.png)

## Apple Music i AirPlay

Otwórz AirPlay w miniodtwarzaczu, żeby wybrać jedno lub kilka wyjść Apple Music i osobno ustawić ich głośność. Apple Music i Spotify mają też opcję łagodnej zmiany głośności przy pauzie i wznowieniu.

![AirPlay z fikcyjnymi głośnikami i osobnymi suwakami głośności](screenshots/airplay.png)

| Aplikacja | Co działa |
| --- | --- |
| Apple Music | Odtwarzanie, informacje o utworze, łagodna zmiana głośności i AirPlay |
| Spotify | Odtwarzanie, informacje o utworze i łagodna zmiana głośności |
| VLC | Odtwarzanie i podstawowe informacje o utworze |
| Safari | Sterowanie, gdy Safari jest już bieżącym źródłem Now Playing w macOS |
| Inne aplikacje | Można je dodać do listy. Informacja o obsłudze jest w ustawieniach. |

Na zrzutach ekranu widać fikcyjne utwory i urządzenia.

## Kompilacja ze źródeł

Z Xcode 16 lub nowszym uruchom `swift test` i `./scripts/build-app.sh`. Otwórz `build/Shixpeer Play.app`. Podpisywanie i poświadczenie opisuje [instrukcja wydawania](releasing.md).

## Strona i zasady dystrybucji

[Play na shixpeer.com](https://shixpeer.com/pl/globe/play/)

Każdy może korzystać z Play i udostępniać go w celach niekomercyjnych. Użycie i dystrybucja w celach komercyjnych są zabronione.
