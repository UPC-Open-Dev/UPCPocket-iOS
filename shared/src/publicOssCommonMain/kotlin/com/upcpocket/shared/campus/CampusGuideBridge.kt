package com.upcpocket.shared.campus

import com.upcpocket.core.campus.CampusPublicLinks
import com.upcpocket.core.campus.SportsVenueGuides

object CampusGuideBridge {
    val accountName: String get() = SportsVenueGuides.accountName
    val gymMenuPath: String get() = SportsVenueGuides.gymMenuPath
    val poolMenuPath: String get() = SportsVenueGuides.poolMenuPath
    val gymRulesUrl: String get() = SportsVenueGuides.gymRulesUrl
    val poolIntroUrl: String get() = SportsVenueGuides.poolIntroUrl
    val academicCalendar: String get() = CampusPublicLinks.academicCalendar
    val academicSystem: String get() = ""
    val academicScores: String get() = ""
    val digitalCampus: String get() = CampusPublicLinks.digitalCampus
    val academicAffairs: String get() = CampusPublicLinks.academicAffairs
    val schoolDirectory: String get() = CampusPublicLinks.schoolDirectory
    val guzhenkouPower: String get() = ""
    val weeklyTimetable: String get() = ""
    val freeClassrooms: String get() = ""
    val zhidao: String get() = CampusPublicLinks.zhidao
    val weizhen: String get() = CampusPublicLinks.weizhen
    val yuketang: String get() = CampusPublicLinks.yuketang
    val ketangpai: String get() = CampusPublicLinks.ketangpai
    val cloudClassroom: String get() = CampusPublicLinks.cloudClassroom
    val webVpnHelp: String get() = CampusPublicLinks.webVpnHelp
    val tangdaowanPower: String get() = ""
    val tangdaowanLibrarySeats: String get() = ""
    val guzhenkouEastLibrarySeats: String get() = ""
    val qiushiLibrarySeats: String get() = ""
    val openStreetMapCopyright: String get() = CampusPublicLinks.openStreetMapCopyright
}
