# PauzePraat – "Pauze = Donker"

PauzePraat (Project Broodje) is een schoolapp die leerlingen beloont voor een telefoonvrije pauze. Druk op de zon (of tik op een NFC-sticker): de pauze start en op Android wordt de telefoon vastgezet op de app. Druk op **Pauze klaar** en je krijgt punten. Punten wissel je in de kantine in voor een gezond broodje.

- **Web-app:** https://jillselten.github.io/project-broodje/
- **Android-app:** download de APK onder **Releases**

## Wat werkt (offline, zonder server)
- Alleen een naam, geen account.
- 1 punt per offline minuut (min. 2, max. 30 per pauze); +5 buiten (via sticker); +50% met een squad.
- **Squad:** de starter toont een 6-cijferige code (15 min geldig); vrienden typen die over en tonen een bevestigcode die de starter intypt.
- **Klassement:** je eigen echte pauzes per dag en je records.
- **Kantine:** één vast toestel in kantine-modus controleert vouchercodes en het controlegetal (wisselt elke 30 s) en onthoudt welke codes al zijn uitgegeven.
- **Automatische updates:** de Android-app haalt bij elke start de nieuwste `index.html` van GitHub Pages op en gebruikt die bij de volgende start. Punten blijven bewaard.

## Bijwerken
Pas `index.html` aan en push naar `main`. GitHub Pages publiceert hem; alle Android-apps nemen hem automatisch over. Alleen wijzigingen in `android/` vragen een nieuwe APK.

## Android-app bouwen
Nodig: JDK 17, Android SDK (platform 34) en Gradle 8.7.
```
copy index.html android\app\src\main\assets\index.html
cd android
gradle assembleDebug
```

## Beperkingen
- Geen klassement met anderen: daarvoor is een online database nodig (volgende versie).
- De controle-codes gebruiken een geheim dat in de app zit; wie de code uitpluist kan vouchers namaken. De online versie hoort dit op een server te controleren.
- iPhone: alleen de web-app; vastzetten werkt alleen in de Android-app (zet "App vastzetten" aan in Instellingen).
