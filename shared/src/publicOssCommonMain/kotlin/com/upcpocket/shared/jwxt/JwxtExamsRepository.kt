package com.upcpocket.shared.jwxt

import com.upcpocket.shared.PocketResult
import com.upcpocket.shared.closedSourceResult
import com.upcpocket.shared.timetable.TimetableAuthorization

class JwxtExamsRepository internal constructor() {
    suspend fun beginLogin(): JwxtLogin = JwxtLogin()

    suspend fun end(login: JwxtLogin) = login.cancelRequests()

    suspend fun completeSavedLogin(login: JwxtLogin, username: String, password: String, authorization: TimetableAuthorization): PocketResult<JwxtExamOptionsResult> = closedSourceResult()

    suspend fun completeWebCallback(
        login: JwxtLogin,
        rawCallback: String,
        authorization: TimetableAuthorization,
    ): PocketResult<JwxtExamOptionsResult> = closedSourceResult()

    suspend fun query(login: JwxtLogin, termId: String, categoryId: String): PocketResult<JwxtExamResult> = closedSourceResult()

    suspend fun loadInClassOptions(login: JwxtLogin): PocketResult<JwxtExamOptionsResult> = closedSourceResult()

    suspend fun queryInClass(
        login: JwxtLogin, termId: String, categoryId: String,
    ): PocketResult<JwxtExamTable<JwxtInClassExam>> = closedSourceResult()

    suspend fun queryLevel(login: JwxtLogin): PocketResult<JwxtExamTable<JwxtLevelExam>> = closedSourceResult()

    suspend fun loadDeferredOptions(login: JwxtLogin): PocketResult<JwxtExamOptionsResult> = closedSourceResult()

    suspend fun queryDeferred(login: JwxtLogin, termId: String): PocketResult<JwxtExamTable<JwxtDeferredExam>> = closedSourceResult()

    suspend fun queryMakeupStatus(login: JwxtLogin): PocketResult<JwxtMakeupStatus> = closedSourceResult()

    suspend fun queryAcademic(
        login: JwxtLogin, kind: JwxtAcademicPageKind, term: String?, secondary: String?, page: Int,
    ): PocketResult<JwxtAcademicPage> = closedSourceResult()

    suspend fun queryGradeDetail(login: JwxtLogin, row: JwxtAcademicRow): PocketResult<JwxtAcademicPage> = closedSourceResult()

    suspend fun loadClassroomOptions(
        login: JwxtLogin, campus: String?, term: String?, periodMode: String?,
    ): PocketResult<JwxtClassroomOptions> = closedSourceResult()

    suspend fun queryClassroom(login: JwxtLogin, selection: JwxtClassroomSelection): PocketResult<JwxtAcademicPage> = closedSourceResult()
}
