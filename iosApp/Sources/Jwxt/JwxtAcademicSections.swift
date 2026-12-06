import Foundation
import UPCPocketKit

enum JwxtArea: String, CaseIterable, Identifiable {
    case exams = "考试"
    case grades = "成绩"
    case plan = "培养方案"
    case schedule = "课表"
    case selection = "选课"
    case classrooms = "教室排课"
    case profile = "学籍"
    case notices = "通知"

    var id: Self { self }

    var sections: [AcademicSection] {
        switch self {
        case .exams: []
        case .grades: [.grades]
        case .plan: [.completion, .executionPlan]
        case .schedule: [.timetable, .calendar]
        case .selection: [.selections, .preSelections, .teachingProgress]
        case .classrooms: []
        case .profile: [.profile, .graduation, .warnings, .statusChanges]
        case .notices: [.announcements, .messages, .leaves]
        }
    }
}

enum AcademicSection: String, Identifiable {
    case grades = "教务成绩"
    case completion = "学业完成情况"
    case executionPlan = "执行计划"
    case timetable = "教务课表"
    case calendar = "教学周历"
    case selections = "选课结果"
    case preSelections = "预选结果"
    case teachingProgress = "教学进度"
    case profile = "学籍卡片"
    case graduation = "毕业课程"
    case warnings = "学业预警"
    case statusChanges = "学籍异动"
    case announcements = "公告"
    case messages = "消息"
    case leaves = "留言"

    var id: Self { self }

    var kind: JwxtAcademicPageKind {
        switch self {
        case .grades: .grades
        case .completion: .completion
        case .executionPlan: .executionPlan
        case .timetable: .timetable
        case .calendar: .calendar
        case .selections: .selections
        case .preSelections: .preSelections
        case .teachingProgress: .teachingProgress
        case .profile: .profile
        case .graduation: .graduation
        case .warnings: .warnings
        case .statusChanges: .statusChanges
        case .announcements: .announcements
        case .messages: .messages
        case .leaves: .leaves
        }
    }

    var secondaryTitle: String { self == .timetable ? "教学周" : "成绩显示" }
}

struct AcademicSectionData {
    var page: JwxtAcademicPage?
    var term: String?
    var secondary: String?

    var filtersChanged: Bool {
        guard let page else { return false }
        return page.term != term || page.secondary != secondary
    }

    mutating func update(_ page: JwxtAcademicPage) {
        self.page = page
        term = page.term
        secondary = page.secondary
    }
}

struct AcademicDetail: Identifiable {
    let id = UUID()
    let title: String
    var page: JwxtAcademicPage?
    var issue: PocketIssue?
}
