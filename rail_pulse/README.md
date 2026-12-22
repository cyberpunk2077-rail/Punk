# RailMate

Live train status, trains between stations, train route search, station timetables,
train exceptions and heritage trains, in a responsive Flutter app (phone, tablet, desktop, web).

## Run

```
flutter pub get
flutter run            # pick a device: Android, iOS, Chrome or Windows
flutter test           # data integrity, logic and UI smoke tests at 360 / 820 / 1400 px
```

## Features

| Area | Where |
| --- | --- |
| Live status (timetable estimate, delay adjust, journey-date picker) | `lib/screens/train_detail_screen.dart` |
| "I'm on this train": GPS fix snapped onto the route, delay worked out from it | `lib/services/gps_locator.dart` |
| Running-now list with pulsing markers | `lib/screens/live_hub_screen.dart` |
| Trains between stations (date, type filter, sort) | `lib/screens/between_screen.dart` |
| Route & schedule by train number/name | `pickTrain()` in `lib/widgets/common.dart` |
| Station timetable (next 2/4/8 h or all day) | `lib/screens/stations_screen.dart` |
| Exceptions (cancelled / rescheduled / diverted / short-terminated) | `lib/screens/exceptions_screen.dart` |
| Heritage trains | `lib/screens/heritage_screen.dart` |
| Saved trains & recent searches (stored on device) | `RailRepository` |

Layout: bottom navigation under 700 px wide, a navigation rail above that, and an
extended rail above 1150 px. Content is capped at a readable width.

## Data

`assets/data/trains.json` is generated from the Indian Railways "Train details" CSV:
**11,112 trains, 8,148 stations, 186,119 stops**.

```
python tool/convert_csv.py ../Train_details_22122017.csv assets/data/trains.json
```

What the converter does:
- Rejoins 5 rows that a line break inside a station name ("KALGURKI H" / "K") split in two.
- Works out the journey day for each stop from the clock times. The CSV has no day column.
- Takes full station names from the source/destination columns where the stop names are
  cut off at 12 characters.
- Sorts trains into types from their names and numbers: Rajdhani, Shatabdi, Duronto,
  Garib Rath, Superfast, Express, Passenger, MEMU, DEMU, Suburban, Special and others.

`assets/data/overlay.json` is edited by hand and adds what the CSV lacks:
- coordinates for about 60 major stations, which GPS mode needs
- current codes for renamed stations (PRYJ→ALD, DDU→MGS, MMCT→BCT, RKMP→HBJ, VGLJ→JHS)
- readable names for some trains, and heritage notes
- demo exception notices

Limits of this CSV: it dates from 2017 and has no running days, classes, platforms or
coordinates. The app shows "Days n/a" and lists those trains for any date. Newer trains,
such as Vande Bharat, aren't in it. For running days, newer trains and real running status,
plug a licensed API into `RailDataSource` (`lib/data/rail_repository.dart`), or add the
missing fields to `overlay.json`.

## How the live position works

- **Timetable mode.** Takes the scheduled time at each stop plus the delay and places the
  train on the segment between two stops, in proportion to elapsed time.
- **GPS mode.** Snaps the phone's location onto the route (straight lines between station
  coordinates), turns that into kilometres from the origin, and compares it with the
  scheduled time at that point to get the delay. Real track geometry (polylines) would
  make this more accurate.
