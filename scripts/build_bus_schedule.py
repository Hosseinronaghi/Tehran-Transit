"""Pack saved IranTracking BusStationStaticTimeTable responses for offline use.

One JSON response per <line>-<R|B>-<station>.json. Preserve download mtimes.
Optional third argument supplies additional exact station responses. No interpolation.
"""
from pathlib import Path
import collections
import json
import re
import sys


def terminals(stations):
    first = {}
    for station, record in stations.items():
        for pos in record["positions"]:
            key = (int(pos["line"]), "R" if pos["is_forward"] else "B")
            entry = (int(pos["position"]), int(station))
            first[key] = min(first.get(key, entry), entry)
    return {key: pair[1] for key, pair in first.items()}


def times(slots):
    if not isinstance(slots, list):
        raise ValueError("Invalid group")
    result = set()
    for slot in slots:
        value = slot["StaticTime"]
        if not re.fullmatch(r"(?:[01][0-9]|2[0-3]):[0-5][0-9]", value):
            raise ValueError(f"Bad time {value!r}")
        result.add(int(value[:2])*60 + int(value[3:]))
    overnight = bool(slots) and slots[0]['StaticTime'] >= '18:00' and slots[-1]['StaticTime'] < '12:00'
    return sorted(result, key=lambda x: x+1440 if overnight and x<720 else x)


def build(directory, target, complete=True, extra=None):
    source = Path(__file__).resolve().parents[1] / "assets/data/tehran_bus_stations.json"
    stops = json.loads(source.read_text())
    first = terminals(stops)
    output = {}
    missing, empty = [], []
    totals = collections.Counter()
    files = [directory / f"{line}-{direction}-{station}.json" for (line, direction), station in sorted(first.items())]
    if extra:
        files += sorted(extra.glob('*.json'))
    for path in files:
        name = path.name
        line, direction, station = path.stem.split('-')
        if direction not in ('R','B') or not any(str(pos['line'])==line and pos['is_forward']==(direction=='R') for pos in stops[station]['positions']):
            raise ValueError(f'Wrong station or direction {name}')
        if not path.exists():
            missing.append(name)
            continue
        data = json.loads(path.read_text())
        groups = [times(data[k]) for k in ("Normal", "HalfHoliday", "Holiday")]
        if not any(groups):
            empty.append(name)
            continue
        received = path.stat().st_mtime_ns // 1000000
        expires = data["ValidUntil"]
        day = data.get("CurrentDayType", 0)
        if type(expires) is not int or expires <= received or day not in range(4):
            raise ValueError(name)
        if f"{station}_{line}_{direction}" in output:
            raise ValueError(f'Duplicate {name}')
        output[f"{station}_{line}_{direction}"] = [expires, received, day, *groups]
        totals.update({k:len(v) for k,v in zip(("normal","half","holiday"),groups)})
    if not output or (complete and missing):
        raise ValueError(f"Missing responses {missing}")
    print(len(output), "directions,",len({k.split('_')[1] for k in output}),"lines,",
          len(empty),"empty,",len(missing),"unavailable,",sum(totals.values()),"slots",totals)
    target.write_text(json.dumps(output,separators=(',',':'),sort_keys=True)+'\n')


if __name__ == "__main__":
    build(Path(sys.argv[1]),Path(sys.argv[2]),extra=Path(sys.argv[3]) if len(sys.argv)>3 else None)
