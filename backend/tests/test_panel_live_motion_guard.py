"""The panel's live maps move each driver ALONG his line, on time (owner
2026-12-14, drawing https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn:
"conductores sobre la calle y en tiempo real").

Before, the Inicio and the Mapa slid each arrow in a straight line from one
reading to the next over the gap between them: ~5 s behind the car and
cutting every corner through the blocks. Now one shared, hand-written chunk
(live-motion-Cruise2026.js, CLAUDE.md #30) projects every fix onto the
driver's line (his own navigation line, #127; else the panel's suggestion;
a free driver: the street the map draws), rounds the corners like the app
(route_fillet.dart) and runs the arrow along it at his speed — at most 3 s
past the next expected fix, never backwards — with ONE animation loop.

The behaviour is checked on the real code through node (pure functions and
the engine on a mocked map); the pins fail if a rewrite brings the straight
slide or a per-driver loop back.
"""
import json
import re
import shutil
import subprocess
from pathlib import Path

import pytest

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
ENGINE = "live-motion-Cruise2026.js"
MAPS = ("home-Cruise2026.js", "fleet-map-Cruise2026.js")


def _read(name: str) -> str:
    return (ASSETS / name).read_text(encoding="utf-8")


def test_engine_is_standalone_and_pinned():
    src = _read(ENGINE)
    assert src.count("guard-pin panel_live_motion") == 1
    # No imports: it parses and runs on its own, and node can test it.
    assert not re.search(r"^\s*import[\s{]", src, re.M)
    for name in ("export function filletRoute", "export function pathOf", "export class LineFollower",
                 "export function createLiveMotion", "export function navRoutes", "export function streetAt"):
        assert name in src, name
    # Rounded like the app: 12 m reach, 8° minimum turn, 8 steps per curve.
    assert "export const REACH_M=12,MIN_TURN_DEG=8,CURVE_STEPS=8" in src
    # Never more than 3 s of guess past the next expected fix; catch-up capped.
    assert "export const LEAD_PAST_S=3" in src and "export const CATCH_UP=1.4" in src
    # No silent failures.
    assert 'console.warn("[LiveMotion]"' in src


def test_one_animation_loop_for_every_arrow():
    src = _read(ENGINE)
    calls = re.findall(r"requestAnimationFrame\(([^)]*)\)", src)
    assert calls and set(calls) == {"frame"}
    # Paused with the tab hidden.
    assert 'document.addEventListener("visibilitychange",onVis)' in src
    for name in MAPS:
        assert "requestAnimationFrame(" not in _read(name), name


@pytest.mark.parametrize("name,pin", [("home-Cruise2026.js", "home_live_motion"),
                                      ("fleet-map-Cruise2026.js", "fleet_live_motion")])
def test_maps_load_the_engine_lazily(name, pin):
    src = _read(name)
    assert src.count(f"guard-pin {pin}") == 1
    # Loaded beside the page (never a static import: a failed file must not
    # take the page down); a failure is said, retried, then the arrows are
    # put on each reading.
    assert 'import(n?`./live-motion-Cruise2026.js?retry=${n}`:"./live-motion-Cruise2026.js")' in src
    assert 'import"./live-motion-Cruise2026.js"' not in src and 'from"./live-motion-Cruise2026.js"' not in src
    assert '[LiveMotion] engine not loaded' in src
    # The straight slide between readings is gone.
    assert "from.lat+(to.lat-from.lat)*k" not in src
    assert "lng:from.lng+(to.lng-from.lng)*k" not in src
    # Fixes from the live stream go to the engine with speed, heading and capture time.
    assert "eng.fix(" in src and "tsMs:d.captured_at?Date.parse(d.captured_at):null" in src
    assert "lm.navRoutes(apiGet)" in src


def test_inicio_draws_the_drivers_own_line():
    src = _read("home-Cruise2026.js")
    assert src.count("guard-pin home_nav_lines") == 1
    assert "t.nav_at||null" in src
    # Gold to white over what is left, in the same layer as before.
    assert 'map.getSource("ch-routes")?.setData(fc(routeF))' in src
    assert "eng.remaining(t.driver_id,key)" in src
    # No nav line yet, or the car 250 m off it: the panel's own line.
    assert "const NAV_OFF_M=250;" in src and "eng.lineOff(t.driver_id)>NAV_OFF_M" in src


def test_mapa_card_route_uses_the_nav_line():
    src = _read("fleet-map-Cruise2026.js")
    assert src.count("guard-pin fleet_nav_line") == 1
    assert "d.trip.nav_at||null" in src
    assert "eng.remaining(sel.id,key)" in src
    # Rule 92 otherwise: Directions from the browser, unchanged.
    assert "fetchStreetRoute(from,target,token)" in src


def test_nav_line_asked_only_on_change_and_within_budget():
    src = _read(ENGINE)
    assert "apiGet(`/admin/trips/${id}/live`" in src
    assert "const NAV_MIN_GAP_MS=15000,NAV_PER_MIN=20;" in src


@pytest.mark.skipif(shutil.which("node") is None, reason="node not installed")
def test_chunks_parse(tmp_path):
    for name in (ENGINE, *MAPS):
        copy = tmp_path / (name + ".mjs")
        copy.write_text(_read(name), encoding="utf-8")
        r = subprocess.run(["node", "--check", str(copy)], capture_output=True, text=True)
        assert r.returncode == 0, r.stderr


# The behaviour, on the real code (node). Local metres east/north of a point
# in Hallandale Beach; a route with right-angle corners, a short jog and a
# slight bend.
_NODE_TEST = r"""
let T=0;const rafQ=[];
globalThis.performance={timeOrigin:1.7e12,now:()=>T};
globalThis.requestAnimationFrame=f=>{rafQ.push(f);return rafQ.length};globalThis.cancelAnimationFrame=()=>{};
globalThis.document={visibilityState:"visible",addEventListener(){},removeEventListener(){}};
const M=await import(process.argv[2]);
const D2R=Math.PI/180,lng0=-80.14,lat0=25.99,kx=111320*Math.cos(lat0*D2R),KY=110540;
const LL=(x,y)=>[lng0+x/kx,lat0+y/KY];
const XY=c=>[(c[0]-lng0)*kx,(c[1]-lat0)*KY];
const near=(a,b,e)=>Math.abs(a-b)<=e;
const out={};
let seed=17;const rnd=()=>{seed=(seed*16807)%2147483647;return seed/2147483647};

// 1) Rounded corners exactly like the app.
{const f=M.filletRoute([LL(0,0),LL(0,100),LL(100,100)]).map(XY);
 const mid=f[1+4];
 out.lCorner={n:f.length,p0:near(f[1][0],0,1e-6)&&near(f[1][1],88,1e-6),p2:near(f[9][0],12,1e-6)&&near(f[9][1],100,1e-6),
  mid:near(mid[0],3,1e-6)&&near(mid[1],97,1e-6),ends:near(f[0][1],0,1e-6)&&near(f[10][0],100,1e-6)};
 const g=M.filletRoute([LL(0,0),LL(0,10),LL(10,10)]).map(XY);
 out.shortSeg=near(g[1][1],5,1e-6)&&near(g[9][0],5,1e-6);
 const h=M.filletRoute([LL(0,0),LL(0,100),LL(5,200)]);
 out.gentle=h.length===3;
 out.empty=M.filletRoute([LL(0,0)]).length===0&&M.filletRoute(null).length===0;}

// 2) Projection.
{const P=M.pathOf([LL(0,0),LL(100,0)]);const q=LL(50,5);const pr=M.projectLL(P,q[0],q[1]);
 out.project=near(pr.s,50,0.01)&&near(pr.d,5,0.01);
 const r=M.projectLL(P,LL(-20,0)[0],LL(-20,0)[1]);out.projectEnd=near(r.s,0,1e-6)&&near(r.d,20,0.01);}

// 3) The follower: ON the rounded line every frame, never backwards, on time.
const route=[LL(0,0),LL(0,200),LL(150,200),LL(150,215),LL(400,215),LL(420,600)];
const P=M.pathOf(route);
function drive(gapS,V,noise,ms0=0,msEnd=70000){
 const f=new M.LineFollower(P,"k");f.interval=gapS;let maxOff=0,back=0,prev=null,maxLag=0,n=0,sum=0;
 for(let ms=ms0;ms<=msEnd;ms+=16){const now=1.7e12+ms;const real=10+V*ms/1000;
  if(real>P.len-5)break;
  if(ms%(gapS*1000)<16){const q=M.xyAt(P,real);const ll=M.toLL(P,q[0]+(rnd()-.5)*2*noise,q[1]+(rnd()-.5)*2*noise);
   f.onFix(ll[0],ll[1],{speed:V+(rnd()-.5)*0.6,tsMs:now-350,nowMs:now})}
  f.tick(0.016,now);if(f.shown==null)continue;
  const p=f.position;const pr=M.projectLL(P,p[0],p[1]);maxOff=Math.max(maxOff,pr.d);
  if(prev!=null&&f.shown<prev-1e-9)back++;prev=f.shown;
  if(ms>6000){const lag=Math.abs(real-f.shown);maxLag=Math.max(maxLag,lag);sum+=lag;n++}}
 return{maxOff,back,maxLag,meanLag:sum/n};}
out.drive1s=drive(1,11,5);out.drive5s=drive(5,11,5);out.slow=drive(1,3,4);

// Parked: speed ~0 and the GPS wander never creep it forward.
{const f=new M.LineFollower(P,"k");f.interval=5;let first=null;
 for(let ms=0;ms<=120000;ms+=16){const now=1.7e12+ms;if(ms%5000<16){const q=M.xyAt(P,250);const ll=M.toLL(P,q[0]+(rnd()-.5)*12,q[1]+(rnd()-.5)*12);f.onFix(ll[0],ll[1],{speed:0.3,tsMs:now-200,nowMs:now})}
  f.tick(0.016,now);if(ms===1008)first=f.shown}
 out.parked={first,last:f.shown};}

// Silence: the guess stops at most LEAD_PAST_S past the next expected fix.
{const f=new M.LineFollower(P,"k");f.interval=2;const V=10;let lastFixS=0;
 for(let ms=0;ms<=40000;ms+=16){const now=1.7e12+ms;const real=10+V*ms/1000;
  if(ms<=10000&&ms%2000<16){const q=M.xyAt(P,real);const ll=M.toLL(P,q[0],q[1]);f.onFix(ll[0],ll[1],{speed:V,tsMs:now,nowMs:now});lastFixS=real}
  f.tick(0.016,now)}
 out.silence={ahead:f.shown-lastFixS,cap:V*(2+M.LEAD_PAST_S)};}

// 4) The engine on a mocked map: a free driver east on street A, then north
// on street B (two features joined at a tile cut, plus a footpath that must
// never steer him); one street query per fix; one frame pending at a time.
{const feats=[
  {properties:{class:"street"},geometry:{type:"LineString",coordinates:[LL(-300,0),LL(-100,0),LL(0,0)]}},
  {properties:{class:"street"},geometry:{type:"LineString",coordinates:[LL(0,0),LL(200,0),LL(300,0)]}},
  {properties:{class:"tertiary"},geometry:{type:"LineString",coordinates:[LL(200,-300),LL(200,0),LL(200,300)]}},
  {properties:{class:"path"},geometry:{type:"LineString",coordinates:[LL(150,-50),LL(150,50)]}}];
 out.carOnly=M.streetLines(feats).length===3;
 const Z=16,ws=512*2**Z;const merc=(lng,lat)=>[(lng+180)/360*ws,(1-Math.log(Math.tan(Math.PI/4+lat*D2R/2))/Math.PI)/2*ws];const C=merc(...LL(100,0));
 let queries=0,maxPending=0,offScreenSets=0;
 const map={getZoom:()=>Z,getStyle:()=>({layers:[{id:"road-street",type:"line"},{id:"road-label",type:"symbol"}]}),
  project:([lng,lat])=>{const p=merc(lng,lat);return{x:p[0]-C[0]+800,y:p[1]-C[1]+500}},getContainer:()=>({clientWidth:1600,clientHeight:1000}),
  queryRenderedFeatures:()=>{queries++;return feats},getBounds:()=>({getWest:()=>LL(-400,0)[0],getEast:()=>LL(400,0)[0],getSouth:()=>LL(0,-400)[1],getNorth:()=>LL(0,400)[1]}),on(){},off(){}};
 const eng=M.createLiveMotion(map);
 const mk={setLngLat(ll){this.ll=ll}},far={sets:0,setLngLat(){this.sets++}};
 eng.track(7,mk,{style:{}},LL(-200,0)[1],LL(-200,0)[0]);
 eng.track(8,far,{style:{}},26.5,-80.5);   // off-screen: never touched after placing
 const A=M.pathOf([LL(-300,0),LL(300,0)],0),B=M.pathOf([LL(200,-300),LL(200,300)],0);
 const truth=s=>s<=400?[-200+s,0]:[200,s-400];let maxOff=0,fixes=0,maxLag=0;
 for(let ms=0;ms<=65000;ms+=16){T=ms;const s=10*ms/1000;
  if(ms%2000<16){const q=truth(s);const p=LL(q[0]+(rnd()-.5)*8,q[1]+(rnd()-.5)*8);fixes++;
   eng.fix(7,{lat:p[1],lng:p[0],speed:10,heading:(s<=400?90:0)+(rnd()-.5)*10,tsMs:1.7e12+ms-200});
   eng.fix(8,{lat:26.5,lng:-80.5,speed:0});}
  maxPending=Math.max(maxPending,rafQ.length);const q=rafQ.splice(0);for(const f of q)f(T);
  if(ms<4000)continue;const p=eng.pos(7);const ll=[p.lng,p.lat];const xy=XY(ll);
  const dCorner=Math.hypot(xy[0]-200,xy[1]);
  const off=Math.min(M.projectLL(A,ll[0],ll[1]).d,M.projectLL(B,ll[0],ll[1]).d);
  if(dCorner>30)maxOff=Math.max(maxOff,off);
  if(Math.abs(s-400)>60)maxLag=Math.max(maxLag,M.metersLL(ll,LL(...truth(s))))}
 out.street={maxOff,maxLag,queries,fixes,maxPending,offScreenSets:far.sets};
 eng.destroy();}

// 5) Line mode in the engine: a nav line, a 60 m excursion, back on it.
{T=0;rafQ.length=0;
 const map={getZoom:()=>15,getStyle:()=>({layers:[]}),project:()=>({x:-1,y:-1}),getContainer:()=>({clientWidth:1,clientHeight:1}),queryRenderedFeatures:()=>[],
  getBounds:()=>({getWest:()=>-81,getEast:()=>-79,getSouth:()=>25,getNorth:()=>27}),on(){},off(){}};
 let progress=0;const eng=M.createLiveMotion(map,{onProgress:()=>progress++});const mk={setLngLat(ll){this.ll=ll}};
 const st=M.pointAt(P,10);eng.track(1,mk,{style:{}},st[1],st[0]);eng.setLine(1,"nav:1:a",route);
 let maxOff=0,back=0,prev=null,away=0,remainingOk=true;
 for(let ms=0;ms<=70000;ms+=16){T=ms;const s=10+11*ms/1000;if(s>P.len-5)break;
  if(ms%1000<16){const q=M.xyAt(P,s);let ll=M.toLL(P,q[0]+(rnd()-.5)*8,q[1]+(rnd()-.5)*8);if(ms>=30000&&ms<36000)ll=M.toLL(P,q[0],q[1]+60);
   eng.fix(1,{lat:ll[1],lng:ll[0],speed:11,tsMs:1.7e12+ms-300})}
  const qq=rafQ.splice(0);for(const f of qq)f(T);if(ms<2000)continue;
  const p=eng.pos(1);const pr=M.projectLL(P,p.lng,p.lat);
  if(ms<30000||ms>42000){maxOff=Math.max(maxOff,pr.d);if(prev!=null&&pr.s<prev-1e-6)back++;prev=pr.s;
   const r=eng.remaining(1,"nav:1:a");if(!r||M.metersLL(r[0],[p.lng,p.lat])>0.01)remainingOk=false}
  else{away=Math.max(away,pr.d);prev=null}}
 out.line={maxOff,back,away,remainingOk,progressPerSec:progress/70};
 eng.setLine(1,null,null);out.line.offLine=eng.remaining(1,"nav:1:a")===null;
 eng.fix(1,{lat:27.2,lng:-80.0,speed:0,tsMs:1.7e12+80000});T=80000;for(const f of rafQ.splice(0))f(T);
 const p=eng.pos(1);out.line.teleport=near(p.lat,27.2,1e-9)&&near(p.lng,-80.0,1e-9);
 eng.destroy();}
console.log(JSON.stringify(out));
"""


@pytest.mark.skipif(shutil.which("node") is None, reason="node not installed")
def test_motion_behaviour_on_the_real_code(tmp_path):
    engine = tmp_path / "live-motion.mjs"
    engine.write_text(_read(ENGINE), encoding="utf-8")
    script = tmp_path / "run.mjs"
    script.write_text(_NODE_TEST, encoding="utf-8")
    r = subprocess.run(["node", str(script), engine.as_uri()], capture_output=True, text=True, timeout=120)
    assert r.returncode == 0, r.stderr
    out = json.loads(r.stdout.strip().splitlines()[-1])

    # Rounded corners: from 12 m before the corner to 12 m after (half a
    # short segment), a quadratic curve; a slight bend keeps its vertex.
    assert out["lCorner"] == {"n": 11, "p0": True, "p2": True, "mid": True, "ends": True}
    assert out["shortSeg"] and out["gentle"] and out["empty"]
    assert out["project"] and out["projectEnd"]

    # The displayed point is always ON the rounded line and never goes back;
    # it keeps up with the car (today it was a whole reading, ~55 m, behind).
    for k in ("drive1s", "drive5s", "slow"):
        d = out[k]
        assert d["maxOff"] < 1e-6, (k, d)
        assert d["back"] == 0, (k, d)
    assert out["drive1s"]["meanLag"] < 4 and out["drive1s"]["maxLag"] < 8
    assert out["drive5s"]["meanLag"] < 6 and out["drive5s"]["maxLag"] < 12
    # Parked does not creep.
    assert out["parked"]["first"] is not None and out["parked"]["last"] == out["parked"]["first"]
    # At most LEAD_PAST_S of guess past the next expected fix.
    assert 0 < out["silence"]["ahead"] <= out["silence"]["cap"]

    # Free driver on the streets the map draws: on the street (but at the
    # corner itself), on time, one query per fix, one frame pending at a time,
    # off-screen arrows untouched.
    s = out["street"]
    assert out["carOnly"]
    assert s["maxOff"] < 0.5 and s["maxLag"] < 10, s
    assert s["queries"] == s["fixes"]
    assert s["maxPending"] <= 1
    assert s["offScreenSets"] == 0

    # Driver with a nav line: on it, never backwards; 60 m off = he leaves it
    # and comes back; what is left of the line starts at the arrow; the trim
    # is offered at most every 250 ms; a 3 km+ jump is placed directly.
    ln = out["line"]
    assert ln["maxOff"] < 0.05 and ln["back"] == 0, ln
    assert ln["away"] > 40
    assert ln["remainingOk"] and ln["offLine"] and ln["teleport"]
    assert ln["progressPerSec"] <= 4.2
