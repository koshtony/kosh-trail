package com.koshtrail.kosh_trail

import com.koshtrail.kosh_trail.geo.GeoMath

/** Test helper: point offset by metres north/east (local flat-earth, fine for < 5 km). */
object TestGeo {
    const val LAT0 = 46.5580
    const val LON0 = 7.9800

    fun lat(northM: Double, lat0: Double = LAT0) = lat0 + northM / GeoMath.M_PER_DEG_LAT
    fun lon(eastM: Double, lat0: Double = LAT0, lon0: Double = LON0) = lon0 + eastM / GeoMath.mPerDegLon(lat0)
}
