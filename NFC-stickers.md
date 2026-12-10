# NFC-stickers voor PauzePraat

Zet op elke sticker één link (een *URL-record*). Tikt iemand met PauzePraat op de sticker, dan start of stopt de pauze en weet de app waar je bent.

## Wat je nodig hebt
- NFC-stickers **NTAG213** (of NTAG215/216). Voor metalen tafels: een *on-metal*-versie.
- Een Android-telefoon met NFC en de gratis app **NFC Tools** (wakdev).
- Op de telefoons van leerlingen: **PauzePraat 1.5 of nieuwer**. Oudere versies herkennen deze links niet.

## Zo schrijf je een sticker
1. Open NFC Tools → **Schrijven** → **Record toevoegen** → **Aangepaste URL / URI** (niet de gewone "URL", die plakt er https:// voor).
2. Plak de link van die plek uit de tabel hieronder → **OK**.
3. Tik op **Schrijven** en houd de telefoon tegen de sticker.
4. Optioneel: **Overige → Vergrendelen**, zodat niemand de sticker kan overschrijven. Let op: dit kan niet meer ongedaan worden.
5. Test: tik met PauzePraat op de sticker (tijdens de pauzetijden).

## Links per Pauzepunt

| Pauzepunt | Plek | Link voor op de sticker |
|---|---|---|
| Kantine, tafel 1 | binnen | `pauzepraat://tik#tik-kantine-1` |
| Kantine, tafel 2 | binnen | `pauzepraat://tik#tik-kantine-2` |
| Aula, zitbanken | binnen | `pauzepraat://tik#tik-aula` |
| Schoolplein, bankjes | buiten | `pauzepraat://tik#tik-plein-bank` |
| Pingpongtafel | buiten | `pauzepraat://tik#tik-pingpong` |
| Voetbalveldje | buiten | `pauzepraat://tik#tik-veld` |

Buiten-stickers geven +5 punten. De pingpongtafel telt ook als challenge.

## Goed om te weten
- De sticker bevat alleen een link, geen gegevens van leerlingen.
- Een sticker kan iedereen kopiëren. De app laat daarom alleen pauzes toe tijdens de pauzetijden, en punten tellen alleen als de telefoon vastzit.
- Nieuwe plek erbij? Die moet eerst in de app (lijst `TAGS` in `index.html`) en daarna op een sticker.
