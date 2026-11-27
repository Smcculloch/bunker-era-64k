// Scene shader. Single source for both builds:
//   native exe  - embedded as a resource, prefixed with "#version 130"
//   three.js    - imported raw, prefixed with "#version 300 es" + precision
// Keep it valid in both dialects (no implicit int->float conversions,
// smoothstep edges always ascending).
uniform vec2 iResolution;
uniform float iTime;
out vec4 o;

#define PI 3.14159265

// A zero the compiler cannot fold. Loops that start from it are not unrolled,
// and functions called inside them are not inlined once per iteration; without
// this, Direct3D-backed browsers take minutes to compile the long ray marches.
#define ZERO min(0, int(iTime))

// Corner i (0..3) of a tetrahedron, for four-sample normals.
vec3 tet(int i) {
    return .5773 * (2. * vec3(((i + 3) >> 1) & 1, (i >> 1) & 1, i & 1) - 1.);
}

// Sun direction (fixed; the camera orbits to change the phase).
const vec3 SUN = vec3(.792, .119, -.599);
// Polar flattening of Jupiter (polar radius / equatorial radius).
const float OBLATE = .935;
// Great Red Spot centre: longitude, latitude (radians).
const vec2 GRS = vec2(-1.75, -.38);

float hash(vec3 p) {
    p = fract(p * .3183099 + .1);
    p *= 17.;
    return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise(vec3 x) {
    vec3 i = floor(x), f = fract(x);
    f = f * f * (3. - 2. * f);
    return mix(mix(mix(hash(i), hash(i + vec3(1, 0, 0)), f.x),
                   mix(hash(i + vec3(0, 1, 0)), hash(i + vec3(1, 1, 0)), f.x), f.y),
               mix(mix(hash(i + vec3(0, 0, 1)), hash(i + vec3(1, 0, 1)), f.x),
                   mix(hash(i + vec3(0, 1, 1)), hash(i + vec3(1, 1, 1)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
    float a = .5, s = 0.;
    for (int i = 0; i < 6; i++) {
        s += a * noise(p);
        p = p * 2.03 + vec3(1.7, 9.2, 3.1);
        a *= .5;
    }
    return s;
}

vec3 rotY(vec3 p, float a) {
    float s = sin(a), c = cos(a);
    return vec3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
}

// Cloud-top colour. p: unit vector in the planet's rotating frame.
vec3 jupiter(vec3 p) {
    float lat = asin(clamp(p.y, -1., 1.));
    float lon = atan(p.z, p.x);

    // Great Red Spot: local coordinates, 0 at centre, 1 at the rim.
    vec2 s = vec2((mod(lon - GRS.x + PI, 2. * PI) - PI) * cos(GRS.y), lat - GRS.y) / vec2(.27, .145);
    float d = length(s);
    float g = exp(-d * d);

    // Zonal jets: each latitude drifts east or west at its own speed.
    vec3 q = rotY(p, cos(lat * 11.) * iTime * .01) * vec3(3., 14., 3.);

    // Turbulence warps the latitude used for the band lookup;
    // bands also pinch around the spot.
    float w = fbm(q);
    float w2 = fbm(q * 2.3 + w * 2. + 7.);
    float latW = lat - (lat - GRS.y) * g * .85 + (w - .5) * .14 + (w2 - .5) * .08;

    // Belts (dark) and zones (bright). cos() puts a bright zone on the equator;
    // narrower bands take over toward the poles.
    float hi = smoothstep(.3, 1., abs(latW));
    float b = cos(latW * 11.) * (1. - .5 * hi) + .35 * sin(latW * 23. + .7)
            + (.2 + .5 * hi) * sin(latW * 37. + 2.);
    float zone = smoothstep(-.7, .9, b);
    vec3 c = mix(vec3(.44, .24, .14), vec3(.90, .83, .70), zone);
    c = mix(c, vec3(.74, .48, .27), .45 * smoothstep(.2, .8, w2) * (1. - zone));
    // Redder northern belt, as on the real planet.
    c = mix(c, vec3(.55, .25, .14), .35 * exp(-pow((latW - .27) / .1, 2.)) * (1. - zone));

    // Fine east-west streaks.
    c *= .82 + .36 * fbm(vec3(q.x * 1.5, latW * 90., q.z * 1.5));

    // Blue-grey festoons along the north edge of the equatorial zone.
    float fest = exp(-pow((lat - .12) / .05, 2.)) * (1. - smoothstep(.3, .55, w2));
    c = mix(c, vec3(.45, .5, .58), .5 * fest);

    // Mottled grey polar regions.
    c = mix(c, vec3(.42, .38, .36) * (.7 + .6 * w), smoothstep(.85, 1.35, abs(lat)));

    // Spot interior: noise twisted round the centre, slowly spinning.
    float sa = 4. * exp(-d * d * 1.5) - iTime * .15;
    vec2 sr = mat2(cos(sa), sin(sa), -sin(sa), cos(sa)) * s;
    float sw = fbm(vec3(sr * 2.5, 3.));
    vec3 spot = mix(vec3(.55, .17, .09), vec3(.84, .42, .26), sw);
    // Pale collar around the spot, then the spot itself.
    c = mix(c, vec3(.9, .82, .7), .45 * smoothstep(.8, 1.1, d) * (1. - smoothstep(1.1, 1.7, d)));
    c = mix(c, spot, 1. - smoothstep(.6, 1.05, d + (sw - .5) * .3));

    return c;
}

vec3 stars(vec3 rd) {
    vec3 col = vec3(0);
    vec3 p = rd * 130.;
    vec3 id = floor(p);
    float h = hash(id);
    if (h > .96) {
        vec3 off = vec3(hash(id + 3.), hash(id + 7.), hash(id + 11.)) - .5;
        float r = length(fract(p) - .5 - off * .6);
        float bright = pow((h - .96) / .04, 3.) * 1.6 + .08;
        vec3 tint = mix(vec3(1., .82, .65), vec3(.7, .82, 1.), hash(id + 5.));
        col += tint * bright * (1. - smoothstep(0., .22, r));
    }
    // Faint band of unresolved stars.
    float band = exp(-pow(dot(rd, normalize(vec3(.3, .9, .3))) * 4.5, 2.));
    float mw = fbm(rd * 5.);
    col += vec3(.012, .014, .02) * band * mw * mw;
    return col;
}

// Stars, Sun and Jupiter along a ray. Units: Jupiter equatorial radii.
vec3 space(vec3 ro, vec3 rd) {
    // Background: stars and the (tiny, distant) Sun.
    vec3 col = stars(rd);
    float sd = max(dot(rd, SUN), 0.);
    // Sun visibility from the camera: 0 when eclipsed by the planet.
    float bs = dot(ro, SUN);
    float vis = max(step(0., bs), smoothstep(.98, 1.02, sqrt(max(dot(ro, ro) - bs * bs, 0.))));
    col += vec3(1., .95, .85) * vis * (pow(sd, 4000.) * 8. + pow(sd, 150.) * .25 + pow(sd, 12.) * .04);

    // Planet: ellipsoid, intersected as a unit sphere in squashed space.
    vec3 S = vec3(1., 1. / OBLATE, 1.);
    vec3 o2 = ro * S, d2 = normalize(rd * S);
    float b = dot(o2, d2);
    float disc = b * b - dot(o2, o2) + 1.;
    // Distance from planet centre to the ray's closest approach.
    float c = sqrt(max(dot(o2, o2) - b * b, 0.));
    float px = 2. / (iResolution.y * 1.6) * length(ro);

    if (b < 0.) {
        // Sunlit haze just above the limb, brighter when looking toward the Sun.
        vec3 cp = normalize(o2 - d2 * b);
        float lit = smoothstep(-.3, .2, dot(cp, SUN));
        // Only outside the disc; the surface branch handles haze over the planet.
        float haze = exp(-max(c - 1., 0.) * 110.) * lit * (.35 + 2.5 * pow(sd, 6.))
                   * clamp((c - 1.) / px + .5, 0., 1.);

        if (c < 1. + px) {
            vec3 h = o2 + d2 * (-b - sqrt(max(disc, 0.)));
            vec3 n = normalize(h * S);
            float mu = max(dot(n, -rd), 0.);
            float dif = max(dot(n, SUN), 0.);

            vec3 surf = jupiter(rotY(h, iTime * .02));
            // Lambert with limb darkening and a soft terminator.
            surf *= dif * (.55 + .45 * pow(mu, .4)) * 1.25;
            // Thin haze layer seen edge-on near the limb.
            surf += vec3(.8, .62, .45) * pow(1. - mu, 5.) * smoothstep(-.1, .3, dot(n, SUN)) * .25;

            col = mix(col, surf, clamp((1. - c) / px + .5, 0., 1.));
        }
        col += vec3(.85, .68, .5) * haze;

        // Seen from inside the shadow: sunlight bent through the atmosphere
        // rings the whole limb. (Exaggerated; this close the real ring is fainter.)
        float ring = exp(-max(c - 1., 0.) * 260.) * clamp((c - 1.) / px + .5, 0., 1.)
                   + exp(-max(c - 1., 0.) * 30.) * .06 * step(1., c);
        col += vec3(1., .5, .22) * ring * (1. - vis) * (.8 + .8 * noise(cp * 9.));
    }
    return col;
}

// ---------------------------------------------------------------------------
// Asia I: spinning cylinder city, 45 km long, 8 km across.
// City space: kilometres, origin at the city centre, long axis = x.
// ---------------------------------------------------------------------------

// cos/sin of the current spin angle, and the direction toward Jupiter.
vec2 gSpin;
vec3 gJup;

vec3 spin(vec3 p) {
    return vec3(p.x, p.y * gSpin.x - p.z * gSpin.y, p.y * gSpin.y + p.z * gSpin.x);
}

float sdCity(vec3 p) {
    vec3 q = spin(p);
    float r = length(q.yz), ax = abs(q.x), ang = atan(q.z, q.y);

    // Hull: capped cylinder with rounded rims.
    vec2 dd = vec2(r - 3.7, ax - 22.2);
    float d = length(max(dd, 0.)) + min(max(dd.x, dd.y), 0.) - .3;

    // Ring ribs every 4.5 km.
    float rx = mod(q.x + 2.25, 4.5) - 2.25;
    d = min(d, max(max(r - 4.26, abs(rx) - .2), ax - 22.7));

    // Twelve rails running the length of the hull.
    float sec = PI / 6.;
    float a = mod(ang + sec * .5, sec) - sec * .5;
    vec2 yz = r * vec2(cos(a), sin(a));
    d = min(d, max(max(abs(yz.x - 4.1) - .14, abs(yz.y) - .1), ax - 22.5));

    // Raised plates of varying height in the bays between ribs and rails.
    float hgt = .03 + .15 * hash(vec3(floor(ang / sec), floor(q.x / 4.5), 2.));
    float al = (mod(ang, sec) - sec * .5) * r, lx = (fract(q.x / 4.5) - .5) * 4.5;
    d = min(d, max(max(r - 4. - hgt, max(abs(al) - .72, abs(lx) - 1.75)), ax - 22.4));

    // End hubs: docking drum, platform disc and spire on the axis.
    d = min(d, max(r - 1.3, abs(ax - 23.5) - 1.6));
    d = min(d, max(r - 2.4, abs(ax - 25.2) - .12));
    d = min(d, max(r - .4, abs(ax - 27.) - 2.2));
    return d;
}

// Fraction of the pixel the city covers (set by marchCity).
float gCov;

// Distance along the ray to the city, or -1 on a miss. Rays that pass within
// a pixel of the surface return the nearest point with partial coverage,
// which antialiases the silhouette.
float marchCity(vec3 ro, vec3 rd) {
    gCov = 0.;
    float b = dot(ro, rd);
    float h = b * b - dot(ro, ro) + 900.;
    if (h < 0.) return -1.;
    h = sqrt(h);
    float t = max(-b - h, 0.), tmax = -b + h;
    float pr = 1. / (iResolution.y * 1.6);
    float mMin = 1., te = -1.;
    for (int i = ZERO; i < 128; i++) {
        float d = sdCity(ro + rd * t);
        if (d < .0003 * t) {
            gCov = 1.;
            return t;
        }
        float m = d / (pr * t);
        if (m < mMin) {
            mMin = m;
            te = t;
        }
        t += d * .9;
        if (t > tmax) break;
    }
    gCov = 1. - mMin;
    return te;
}

// A point light (ship, beacon) at pos, hidden when behind the city hit at t.
float sprite(vec3 pos, vec3 ro, vec3 rd, float t) {
    vec3 v = pos - ro;
    float tb = dot(v, rd);
    if (tb < 0. || (gCov > .5 && tb > t + .5)) return 0.;
    // Never smaller than about a pixel.
    float s = max(.05, tb * 1.5 / (iResolution.y * 1.6));
    float x = (dot(v, v) - tb * tb) / (s * s);
    return exp(-x) + .15 / (1. + x * .25);
}

vec3 shadeCity(vec3 p, vec3 rd, float t) {
    vec3 n = vec3(0);
    for (int i = ZERO; i < 4; i++)
        n += tet(i) * sdCity(p + tet(i) * .012);
    n = normalize(n);
    vec3 q = spin(p);
    float r = length(q.yz), ax = abs(q.x), ang = atan(q.z, q.y);

    vec3 alb = vec3(.2, .21, .23);
    vec3 em = vec3(0);

    float rx = mod(q.x + 2.25, 4.5) - 2.25;
    float ra = (mod(ang + PI / 12., PI / 6.) - PI / 12.) * r;
    bool rib = abs(rx) < .22 && ax < 22.75 && r > 3.95;
    bool rail = abs(ra) < .115 && ax < 22.5 && r > 3.95;

    if (rib || rail) {
        // Lighter metal; small blue-white running lights round each rib.
        alb = vec3(.3, .29, .27);
        if (rib && r > 4.24)
            em += vec3(.45, .7, 1.) * 1.2 * smoothstep(.93, .99, sin(ang * 96.) * .5 + .5)
                * (1. - smoothstep(.04, .1, abs(rx)));
    } else if (r > 3.9 && ax < 22.35) {
        // Hull skin. 256 cells round the circumference, about 100 m each.
        vec2 uv = vec2((ang / (2. * PI) + .5) * 256., q.x / .098);
        // Pixel footprint measured in cells: fine detail fades out beyond 1.
        float fw = t * 2. / (iResolution.y * 1.6) / .098;
        float far = smoothstep(.5, 1.5, fw);

        // Plating: panels of 8x8 cells with dark seams.
        vec2 pc = uv / 8.;
        alb *= .65 + .7 * hash(vec3(floor(pc), 1.));
        vec2 pf = abs(fract(pc) - .5);
        alb *= 1. - .5 * smoothstep(.47, .5, max(pf.x, pf.y)) * (1. - far);

        // Districts: patches where lights are dense.
        float dens = smoothstep(.35, .7, noise(vec3(q.yz * .7, q.x * .22) + 3.));

        // Windows: sharp dots up close, an even glow when too small to resolve.
        vec2 id = floor(uv);
        float prob = .3 * dens;
        float on = step(1. - prob, hash(vec3(id, 7.)));
        float dotl = 1. - smoothstep(.15, .45, length(fract(uv) - .5));
        vec3 warm = vec3(1., .72, .4);
        vec3 lc = mix(warm, vec3(.75, .88, 1.), step(.88, hash(vec3(id, 9.))));
        em += mix(lc * on * dotl * (1. + 2. * hash(vec3(id, 4.))), warm * prob * .45, far);

        // Streets: thin lit lines every 16 cells, inside districts only.
        vec2 sf = abs(fract(uv / 16.) - .5);
        em += vec3(1., .6, .3) * dens * .5 / (1. + fw * 2.)
            * (1. - smoothstep(0., .03, min(sf.x, sf.y)));

        // Landmarks: sparse bright lights that stay visible from far away.
        vec2 uc = uv / 4., ic = floor(uc);
        vec2 jit = vec2(hash(vec3(ic, 5.)), hash(vec3(ic, 6.))) - .5;
        float lm = step(.95 - .1 * dens, hash(vec3(ic, 13.)))
                 * (1. - smoothstep(.04, .2, length(fract(uc) - .5 - jit * .5)));
        em += mix(vec3(1., .8, .55), vec3(.7, .85, 1.), step(.7, hash(vec3(ic, 8.)))) * lm * 2.5;
    } else if (ax > 22.3 && r < 3.9) {
        // End caps and hubs: concentric warm light rings.
        alb = vec3(.26, .26, .27);
        em += vec3(1., .75, .45) * .7 * step(.88, fract(r * 1.6)) * step(1.4, r);
    }

    // No sunlight here. Warm back-light from Jupiter's glowing limb,
    // plus a weak cool fill (artistic licence) so the shape reads.
    float ao = clamp(sdCity(p + n * .4) / .4, 0., 1.);
    float back = max(dot(n, gJup) + .35, 0.) / 1.35;
    float fill = max(dot(n, normalize(vec3(.4, .7, .6))), 0.);
    float fres = pow(1. - max(dot(n, -rd), 0.), 4.);
    vec3 light = vec3(.012, .014, .02)
               + vec3(.95, .58, .32) * back * .8
               + vec3(.25, .32, .45) * fill * .7;
    // Lights are far brighter than the hull (HDR); the post pass blooms them.
    return alb * light * (.35 + .65 * ao) + vec3(.9, .55, .3) * fres * back * .25 + em * 2.;
}

// ---------------------------------------------------------------------------
// Other cities of the cluster, a few hundred km off. Simpler models:
// 0 = sphere, 1 = spoked wheel, 2 = ellipsoid. Object space: spin axis = x.
// ---------------------------------------------------------------------------

vec2 gFarSpin;

vec3 farSpin(vec3 p) {
    return vec3(p.x, p.y * gFarSpin.x - p.z * gFarSpin.y, p.y * gFarSpin.y + p.z * gFarSpin.x);
}

float sdFar(vec3 p, int id) {
    vec3 q = farSpin(p);
    float r = length(q.yz), ax = abs(q.x);
    if (id == 0) {
        // Sphere with an equatorial ring and polar docking spires.
        float d = length(q) - 9.;
        d = min(d, length(vec2(r - 9.1, q.x)) - .55);
        return min(d, max(r - .7, ax - 12.5));
    }
    if (id == 1) {
        // Wheel: rim torus, hub, six spokes.
        float d = length(vec2(r - 11., q.x)) - 1.4;
        d = min(d, max(r - 1.8, ax - 2.2));
        float a = mod(atan(q.z, q.y) + PI / 6., PI / 3.) - PI / 6.;
        vec2 s = r * vec2(cos(a), sin(a));
        return min(d, max(length(vec2(s.y, q.x)) - .35, abs(s.x - 6.) - 5.));
    }
    // Football shape, 40 x 17 x 17 km, with axial spires.
    vec3 e = vec3(20., 8.5, 8.5);
    float k0 = length(q / e), k1 = length(q / (e * e));
    return min(k0 * (k0 - 1.) / k1, max(r - .8, ax - 22.5));
}

// Draws one distant city over col. c: centre in Asia I's frame (km),
// axis: unit spin axis, w: spin rate (rad/s), rad: bounding radius.
vec3 farCity(vec3 col, int id, vec3 c, vec3 axis, float w, float rad, vec3 ro, vec3 rd) {
    vec3 oc = ro - c;
    float b = dot(oc, rd);
    float h = b * b - dot(oc, oc) + rad * rad;
    if (h < 0.) return col;
    h = sqrt(h);
    float t = max(-b - h, 0.), tmax = -b + h;

    // Into the object's own frame.
    vec3 ay = normalize(cross(axis, vec3(.1, .3, -.95)));
    mat3 M = mat3(axis, ay, cross(axis, ay));
    vec3 o2 = oc * M, d2 = rd * M;
    gFarSpin = vec2(cos(iTime * w), sin(iTime * w));

    float pr = 1. / (iResolution.y * 1.6);
    float mMin = 1., te = -1., cov = 0.;
    for (int i = ZERO; i < 64; i++) {
        float d = sdFar(o2 + d2 * t, id);
        if (d < .0003 * t) {
            cov = 1.;
            te = t;
            break;
        }
        float m = d / (pr * t);
        if (m < mMin) {
            mMin = m;
            te = t;
        }
        t += d * .9;
        if (t > tmax) break;
    }
    if (cov < .5) cov = 1. - mMin;
    if (te < 0. || cov <= 0.) return col;

    vec3 p = o2 + d2 * te;
    vec3 n = vec3(0);
    for (int i = ZERO; i < 4; i++)
        n += tet(i) * sdFar(p + tet(i) * .03, id);
    n = normalize(n);
    vec3 q = farSpin(p);

    // Plating in 2 km blocks.
    vec3 alb = vec3(.2, .21, .23) * (.65 + .7 * hash(floor(q / 2.)));

    // Lights follow the structure: cells run round the spin axis and along it,
    // and whole sectors (1.5 km long, a twelfth of a turn wide) are lit or
    // dark together. Dots up close, an even sector glow from afar.
    float qr = length(q.yz), qa = atan(q.z, q.y) / (2. * PI);
    vec3 cl = vec3(qa * 96., q.x / .3, qr / .3);
    vec3 id3 = floor(cl);
    float dens = smoothstep(.3, .8, hash(vec3(floor(q.x / 1.5), floor(qa * 12.), 5.)));
    float prob = .35 * dens;
    float fw = te * 2. / (iResolution.y * 1.6) / .3;
    float far = smoothstep(.5, 1.5, fw);
    vec3 warm = vec3(1., .72, .4);
    vec3 em = mix(warm * step(1. - prob, hash(id3)) * 2.
                      * (1. - smoothstep(.15, .45, length(fract(cl) - .5))),
                  warm * prob * .5, far);
    // Blue-white light rings round the hull every 3 km.
    em += vec3(.5, .72, 1.) * (1. - smoothstep(0., .08, abs(fract(q.x / 3.) - .5))) / (1. + fw);
    // The wheel: two bright window bands right round the rim.
    if (id == 1)
        em += warm * .7 * (1. - smoothstep(.03, .09, abs(abs(q.x) - .6))) * step(10., qr);
    // Landmarks on a 1.2 km grid.
    vec3 cm = q / 1.2;
    em += mix(vec3(1., .8, .55), vec3(.7, .85, 1.), step(.7, hash(floor(cm) + 8.)))
        * step(.9 - .1 * dens, hash(floor(cm) + 13.))
        * (1. - smoothstep(.05, .3, length(fract(cm) - .5))) * 2.;

    vec3 lj = gJup * M;
    float back = max(dot(n, lj) + .35, 0.) / 1.35;
    float fill = max(dot(n, normalize(vec3(.4, .7, .6)) * M), 0.);
    float fres = pow(1. - max(dot(n, -d2), 0.), 4.);
    vec3 light = vec3(.012, .014, .02)
               + vec3(.95, .58, .32) * back * .8
               + vec3(.25, .32, .45) * fill * .7;
    vec3 sc = alb * light + vec3(.9, .55, .3) * fres * back * .25 + em * 1.5;
    return mix(col, sc, cov);
}

// ---------------------------------------------------------------------------
// The tour. Stations: 0 = Asia I (cylinder), 1 = wheel city,
// 2 = North America I (sphere), 3 = Europe IV (football).
// ---------------------------------------------------------------------------

// Centre (km, Asia I's frame), unit spin axis, and how far the docking end
// lies from the centre along that axis.
void station(int k, out vec3 c, out vec3 a, out float e) {
    c = vec3(0);
    a = vec3(1, 0, 0);
    e = 27.;
    if (k == 1) {
        c = vec3(120., -30., -180.);
        a = normalize(vec3(.5, .3, .8));
        e = 4.5;
    }
    if (k == 2) {
        c = vec3(-90., 25., -260.);
        a = normalize(vec3(.2, .95, .2));
        e = 11.5;
    }
    if (k == 3) {
        c = vec3(20., 60., -520.);
        a = normalize(vec3(.8, .3, .5));
        e = 21.;
    }
}

// The whole cluster seen from outside. ro, rd in Asia I's frame (km).
vec3 exterior(vec3 ro, vec3 rd) {
    vec3 col, c, a;
    float e;
    {
        // City axes expressed in the Jupiter frame; +z points away from Jupiter.
        vec3 ax = normalize(vec3(.55, .2, .81));
        vec3 ay = normalize(cross(ax, SUN));
        mat3 R = mat3(ax, ay, cross(ax, ay));
        gJup = SUN * R;

        // 1 g at the 4 km rim: one turn every 127 seconds.
        float sp = iTime * .0495;
        gSpin = vec2(cos(sp), sin(sp));

        // Cluster sits 3 Jupiter radii behind the planet (71492 km per radius).
        col = space(-SUN * 3. + R * ro / 71492., R * rd);

        float t = marchCity(ro, rd);

        // The other stations, far to near, between us and Jupiter.
        station(3, c, a, e);
        col = farCity(col, 2, c, a, .035, 24., ro, rd);
        station(2, c, a, e);
        col = farCity(col, 0, c, a, .033, 13., ro, rd);
        station(1, c, a, e);
        col = farCity(col, 1, c, a, .0298, 13., ro, rd);

        // Still more cities, too far to resolve: faint points of light.
        for (int i = ZERO; i < 24; i++) {
            float fi = float(i);
            float h1 = hash(vec3(fi, 5., 6.)), h2 = hash(vec3(fi, 7., 8.)), h3 = hash(vec3(fi, 9., 1.));
            vec3 pos = vec3((h1 - .5) * 3000., (h2 - .5) * 900., -500. - h3 * 2500.);
            col += mix(vec3(1., .8, .55), vec3(.7, .85, 1.), h2) * (.1 + .45 * h3) * sprite(pos, ro, rd, t);
        }

        if (t > 0.)
            col = mix(col, shadeCity(ro + rd * t, rd, t), gCov);

        // Blinking red beacons on the spire tips.
        float blink = step(.82, fract(iTime * .6)) * 9.;
        col += vec3(1., .12, .06) * blink
             * (sprite(vec3(29.3, 0, 0), ro, rd, t) + sprite(vec3(-29.3, 0, 0), ro, rd, t));

        // Ship traffic: lights running both ways in lanes alongside the hull.
        for (int i = ZERO; i < 12; i++) {
            float fi = float(i);
            float h1 = hash(vec3(fi, 1., 2.)), h2 = hash(vec3(fi, 3., 4.));
            float x = (mod(fi, 2.) * 2. - 1.) * mix(-80., 80., fract(iTime * (.012 + .01 * h1) + h2));
            float rho = 6.5 + 4. * h1;
            vec3 pos = vec3(x, rho * cos(fi * 2.4), rho * sin(fi * 2.4));
            col += mix(vec3(1., .85, .6), vec3(.6, .8, 1.), h2) * 4.5 * sprite(pos, ro, rd, t);
        }
    }
    return col;
}

// Inside a station: distance to the inner surface (positive in the air).
// Station frame: km, spin axis = x. "Down" is away from the axis.
// Interior camera position, for level of detail.
vec3 gRo;

// Height above the inhabited inner surface.
float altitude(vec3 p, int k) {
    float r = length(p.yz);
    if (k == 0) return 3.7 - r;
    if (k == 1) return 1.25 - length(vec2(r - 11., p.x));
    if (k == 2) return 8.6 - length(p);
    return (1. - length(p / vec3(19.5, 8., 8.))) * 8.;
}

// 2D map coordinates on the inner surface, in km.
vec2 ground(vec3 p, int k) {
    float r = length(p.yz), ang = atan(p.z, p.y);
    return k == 1 ? vec2(ang * 12., atan(p.x, r - 11.) * 1.25) : vec2(ang * max(r, 1.), p.x);
}

// Land use: below .4 water, .4 to .5 parkland, above that city.
float landUse(vec3 p, int k) {
    return noise(p * .55 + float(k) * 17.);
}

// gFlat: treat the ground as bare (set once a ray has spent its budget of
// building steps). gBand: set by sdIn when it evaluated buildings.
bool gFlat, gBand;

float sdIn(vec3 p, int k) {
    float alt = altitude(p, k);
    float d = alt;
    gBand = false;
    if (gFlat) {
    } else if (alt > .4) {
        // Well above the rooftops: skip the buildings.
        d = alt - .32;
    } else if (length(p - gRo) < 7.) {
        gBand = true;
        float lu = landUse(p, k);
        // Only near city land; over water and parks the plain ground will do.
        if (lu > .45) {
            // City blocks of 220 m, one building each, heights up to 300 m.
            // Buildings sink into the ground with distance, before they alias.
            vec2 g = ground(p, k);
            vec2 b = g / .22;
            vec2 bf = abs(fract(b) - .5);
            float m = max(bf.x, bf.y);
            float h = smoothstep(.5, .58, lu)
                    * (.04 + .26 * pow(hash(vec3(floor(b), 3.)), 2.))
                    * (1. - smoothstep(3., 7., length(p - gRo)));
            // No buildings on the wheel's ceiling.
            if (k == 1 && cos(g.y / 1.25) < -.3) h = 0.;
            // Never step past this block: the next one may hold a taller building.
            d = min(alt, min(max((m - .32) * .22, alt - h), (.5 - m) * .22 + .03));
        }
    }
    // End walls of the cylinder; Europe IV's axis building joining its poles.
    if (k == 0) d = min(d, 22. - abs(p.x));
    if (k == 3) d = min(d, length(p.yz) - .25);
    return d;
}

// Flight through the interior of station k; v runs 0..1 over the shot.
vec3 interior(int k, float v, vec2 uv) {
    // Camera: above the ground, which wraps up and overhead.
    float a = 1.2 + .6 * v;
    vec3 ro, f;
    if (k == 0) {
        ro = vec3(mix(-19., 4., v), 2.7 * cos(a), 2.7 * sin(a));
        f = vec3(1, 0, 0);
    } else if (k == 1) {
        a = v * .8;
        ro = vec3(.2, 11.55 * cos(a), 11.55 * sin(a));
        f = vec3(0, -sin(a), cos(a));
    } else if (k == 2) {
        a = v * 1.5;
        ro = vec3(1.5, 6.6 * cos(a), 6.6 * sin(a));
        f = normalize(vec3(-.1, -sin(a), cos(a)));
    } else {
        ro = vec3(mix(-13., 3., v), 4.2 * cos(a), 4.2 * sin(a));
        f = vec3(1, 0, 0);
    }
    vec3 up = -normalize(vec3(0., ro.yz));
    f = normalize(f + up * (k == 1 ? .04 : (k == 2 ? .45 : .16)));
    vec3 r = normalize(cross(up, f));
    vec3 rd = normalize(uv.x * r + uv.y * cross(f, r) + 1.3 * f);
    gRo = ro;

    // At most 48 of the (costly) steps among buildings per ray; after that
    // the ray finishes against bare ground.
    float t = 0.;
    int budget = 48;
    gFlat = false;
    for (int i = ZERO; i < 110; i++) {
        float d = sdIn(ro + rd * t, k);
        if (d < .002 + .001 * t) break;
        t += d;
        if (gBand && --budget < 0) gFlat = true;
    }
    // gFlat stays as it ended, so the normal below matches the surface hit.
    vec3 p = ro + rd * t;
    // Normal points into the air.
    vec3 n = vec3(0);
    for (int i = ZERO; i < 4; i++)
        n += tet(i) * sdIn(p + tet(i) * .004, k);
    n = normalize(n);
    float pr = length(p.yz), ang = atan(p.z, p.y);

    // Suns. Asia I and the sphere: one at the centre. Europe IV: none shared,
    // six small district suns instead. The wheel is lit from its ceiling.
    vec3 lit = vec3(.25, .3, .4);
    vec3 glow = vec3(0);
    int ns = k == 3 ? 6 : (k == 1 ? 0 : 1);
    for (int i = ZERO; i < 6; i++) {
        if (i >= ns) break;
        vec3 s = vec3(0);
        float inten = 1., rad = .22;
        if (k == 3) {
            float fi = float(i);
            s = vec3(-13. + fi * 5.2, 3.8 * cos(fi * 2.1), 3.8 * sin(fi * 2.1));
            rad = .08;
        }
        vec3 l = s - p;
        float dl = length(l);
        if (k == 3) inten = 30. / (dl * dl + 6.);
        lit += vec3(1., .96, .88) * inten * (max(dot(n, l / dl), 0.) * .85 + .15);
        // The sun itself, if the ray passes it before reaching the ground.
        vec3 w = s - ro;
        float tb = dot(w, rd);
        if (tb > 0. && tb < t) {
            float d2 = dot(w, w) - tb * tb;
            glow += vec3(1., .93, .8) * (6. * exp(-d2 / (rad * rad)) + .3 / (1. + d2 * 3.));
        }
    }
    if (k == 1) lit = vec3(.95, .93, .88);

    // What the ray hit.
    vec3 col, em = vec3(0);
    float phi = atan(p.x, pr - 11.);  // wheel: angle round the tube, 0 = floor
    bool wall = (k == 0 && abs(p.x) > 21.97) || (k == 2 && abs(p.x) > 7.9)
             || (k == 3 && (abs(p.x) > 18.3 || pr < .3));
    if (wall) {
        // End walls, polar caps, axis building: structural grey.
        col = vec3(.35, .36, .38) * (.7 + .3 * hash(vec3(floor(p.yz * 2.), floor(p.x))));
    } else if (k == 1 && cos(phi) < -.6) {
        // Wheel ceiling: strip of light panels.
        col = vec3(.2);
        em = vec3(1., .97, .9) * 3. * step(.15, fract(ang * 40.));
    } else {
        // Land: water, parkland and city.
        float nz = landUse(p, k) + (fbm(p * 4.) - .5) * .04;
        vec3 green = mix(vec3(.08, .2, .06), vec3(.26, .36, .12), fbm(p * 5.));

        // City. Each block has its own roof colour; streets are dark.
        vec2 b = ground(p, k) / .22;
        vec3 id = vec3(floor(b), 3.);
        vec2 bf = abs(fract(b) - .5);
        float h1 = hash(id), h2 = hash(id + 9.);
        vec3 roof = mix(vec3(.4, .38, .36), vec3(.68, .66, .6), h2);
        roof = mix(roof, vec3(.5, .28, .2), step(.9, h1) * .6);
        roof = mix(roof, vec3(.28, .38, .46), step(h1, .15) * .7);
        float alt = altitude(p, k);
        vec3 urban;
        if (alt > .012) {
            // On a building: roof on top, banded windows down the sides.
            urban = dot(n, -normalize(vec3(0., p.yz))) > .7 ? roof
                  : roof * (.45 + .25 * step(.5, fract(alt * 60.)));
        } else {
            // Street level, or a block too far away to have height.
            urban = mix(roof, vec3(.13, .13, .14), smoothstep(.3, .34, max(bf.x, bf.y)));
            urban = mix(urban, vec3(.3, .29, .28),
                        smoothstep(.12, .6, t * 2. / (iResolution.y * 1.3) / .22));
        }
        col = mix(vec3(.03, .11, .22), green, smoothstep(.39, .41, nz));
        col = mix(col, urban, smoothstep(.5, .52, nz));
    }

    col = col * lit + em;
    // Air: distant ground fades to blue haze.
    col = mix(col, vec3(.45, .62, .9) * (k == 3 ? .5 : .75), 1. - exp(-t * .045));
    return col + glow;
}

void main() {
    vec2 uv = (gl_FragCoord.xy * 2. - iResolution) / iResolution.y;
    vec3 col;
    float fade;

    // 102-second loop: 14 s round Jupiter, then 22 s per station
    // (10 s approach from outside, 12 s inside).
    float T = mod(iTime, 102.);

    if (T < 14.) {
        // Orbit from the sunlit side round toward the shadow.
        float ca = .3 + T * .17;
        vec3 ro = vec3(sin(ca) * 3.4, .5, -cos(ca) * 3.4);
        vec3 f = normalize(-ro);
        vec3 r = normalize(cross(vec3(0, 1, 0), f));
        col = space(ro, normalize(uv.x * r + uv.y * cross(f, r) + 1.6 * f));
        fade = smoothstep(0., 1., T) * (1. - smoothstep(13., 14., T));
    } else {
        int k = int((T - 14.) / 22.);
        float s = T - 14. - 22. * float(k);
        vec3 c, a;
        float e;
        station(k, c, a, e);

        if (s < 10.) {
            // Approach: from 55 km out, down the spin axis to the docking end.
            float u = s / 10.;
            vec3 ro = mix(c + a * (e + 55.) + vec3(0., 14., 42.),
                          c + a * (e + 1.5) + vec3(0., 1.2, 1.5),
                          1. - pow(1. - u, 2.5));
            vec3 f = normalize(mix(normalize(c - ro), -a, smoothstep(.3, 1., u)));
            vec3 r = normalize(cross(k == 2 ? vec3(1, 0, 0) : vec3(0, 1, 0), f));
            col = exterior(ro, normalize(uv.x * r + uv.y * cross(f, r) + 1.6 * f));
            fade = smoothstep(0., .08, u) * (1. - smoothstep(.9, 1., u));
        } else {
            float v = (s - 10.) / 12.;
            col = interior(k, v, uv);
            fade = smoothstep(0., .1, v) * (1. - smoothstep(.93, 1., v));
        }
    }

    // Linear HDR out; post.glsl adds bloom, tone mapping and gamma.
    o = vec4(clamp(col * fade, 0., 60.), 1);
}
