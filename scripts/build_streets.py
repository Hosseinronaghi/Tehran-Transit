"""Build Tehran offline routing graph from Geofabrik Iran OSM PBF (ODbL).
pip install osmium==4.4.0
python scripts/build_streets.py iran.osm.pbf assets/data/streets.gz
"""
import gzip
import json
import sys
from array import array
import osmium

DRIVE = set('motorway trunk primary secondary tertiary unclassified residential living_street service busway bus_guideway'.split())
FOOT = set('steps pedestrian path footway'.split())
YES = {'yes', 'designated', 'permissive'}
DENY = {'no', 'private'}
nodes, edges, places = {}, {}, {}


def inside(x, y):
    return 50.86 < x < 51.78 and 35.43 < y < 35.95


class Streets(osmium.SimpleHandler):
    def node(self, n):
        t = n.tags
        if not ('railway' in t or 'addr:street' in t or 'amenity' in t):
            return
        x, y = n.location.lon, n.location.lat
        if not inside(x, y):
            return
        label = t.get('name:fa') or t.get('name', '')
        if t.get('railway') == 'subway_entrance':
            places['e'+str(n.id)] = [label or 'ورودی مترو', y, x, t.get('wheelchair', 'unknown')]
        elif 'addr:street' in t and 'addr:housenumber' in t:
            places['a'+str(n.id)] = [t['addr:street']+' پلاک '+t['addr:housenumber'], y, x]
        elif label and t.get('amenity') in ('hospital', 'university', 'bus_station', 'clinic', 'theatre', 'cinema'):
            places['p'+str(n.id)] = [label, y, x]

    def way(self, w):
        t = w.tags
        road = t.get('highway')
        if not road or t.get('area') == 'yes' or t.get('access') in DENY:
            return
        kind = road.removesuffix('_link')
        drive = (kind in DRIVE and t.get('motor_vehicle', t.get('vehicle')) not in DENY and t.get('bus') not in DENY) or t.get('bus') in YES
        foot = t.get('foot') in YES or (t.get('foot') not in DENY and (kind in FOOT or kind in DRIVE - {'trunk','motorway','busway','bus_guideway'}))
        if not drive and not foot:
            return
        one = t.get('oneway:bus',t.get('oneway','yes' if kind=='motorway' or t.get('junction')=='roundabout' else 'no'))
        forward = int(foot) | (2 if drive and one != '-1' else 0)
        reverse = int(foot) | (2 if drive and one not in ('yes','1','true') else 0)
        prev = None
        pts = []
        for n in w.nodes:
            if not n.location.valid() or not inside(n.lon, n.lat):
                prev = None
                continue
            pt = (round(n.lat*1e5), round(n.lon*1e5))
            nodes[n.ref] = pt
            pts.append(pt)
            if prev is not None and prev != n.ref:
                if forward:
                    edges.setdefault(prev, []).append((n.ref, forward))
                if reverse:
                    edges.setdefault(n.ref, []).append((prev, reverse))
            prev = n.ref
        label = t.get('name:fa') or t.get('name')
        if label and pts:
            y, x = pts[len(pts)//2]
            places.setdefault((label, y//800, x//800), [label, y/1e5, x/1e5])


def build(src, dst):
    Streets().apply_file(src, locations=True, idx='flex_mem')
    ids = sorted(nodes, key=lambda a: nodes[a])
    index = {k:i for i,k in enumerate(ids)}
    offsets, arcs, coords = array('I',[0]), array('I'), array('I')
    for k in ids:
        coords.extend(nodes[k])
        arcs.extend((index[n]<<2)|m for n,m in edges.get(k,()))
        offsets.append(len(arcs))
    print(len(ids), len(arcs), len(places))
    with open(dst, 'wb') as raw, gzip.GzipFile(fileobj=raw,mode='wb', filename='',mtime=0,compresslevel=6) as f:
        for a in [array('I',[len(ids)]), coords, offsets, arcs]:
            if sys.byteorder != 'little':
                a.byteswap()
            f.write(a)
    with open(dst+'.json','w') as f:
        json.dump(list(places.values()),f,ensure_ascii=False,separators=(',',':'))


if __name__ == '__main__':
    build(*sys.argv[1:])
