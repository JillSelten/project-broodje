# Project Broodje – "Pauze = Donker"

Schoolapp die leerlingen beloont voor een telefoonvrije pauze. Tik met je telefoon op een NFC-sticker (Pauzepunt): de pauze start en de telefoon wordt vastgezet. Tik opnieuw om af te sluiten en punten te krijgen. Punten wissel je in de kantine in voor een gezond broodje via een eenmalige QR-voucher.

## Inhoud
- `index.html` – de complete app (web-app, werkt in elke browser)
- `android/` – Android-app die `index.html` toont en NFC + scherm vastzetten toevoegt
- De APK staat onder **Releases**

## Android-app bouwen
Nodig: JDK 17, Android SDK (platform 34) en Gradle 8.7.

```
copy index.html android\app\src\main\assets\index.html
cd android
gradle assembleDebug
```
De APK komt in `android/app/build/outputs/apk/debug/`.

## Installeren op Android
1. Download de APK uit Releases en open hem; sta installeren uit deze bron toe.
2. Zet in Instellingen **App vastzetten** aan (en "Pincode vragen voor losmaken").

## Beperkingen (prototype)
- Punten en vouchers staan alleen op de eigen telefoon (geen server).
- Klassement en squadgenoten zijn voorbeelddata.
- iPhone: alleen de web-app; apps blokkeren vraagt de Screen Time API van Apple.
