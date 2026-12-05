import Foundation
import Observation
import UPCPocketKit

struct StationItem: Identifiable {
    let id: Int32
    let identity = UUID()
    let name: String
    let department: String?
    let access: String
    let ambiguous: Bool
}
struct StationPage {
    let items: [StationItem]
    let total: Int
    let page: Int
    let hasMore: Bool
}
struct StationMaterial {
    let label: String
    let value: String
    let truncated: Bool
}
struct StationGuide {
    let title: String
    let department: String?
    let summary: String
    let summaryTruncated: Bool
    let place: String?
    let times: String?
    let chargeType: String?
    let charge: String?
    let formCount: Int?
    let startNodes: [String]
    let access: String
    let externalHost: String?
    let materialsState: String
    let materials: [StationMaterial]
    let materialsTruncated: Bool
    let ambiguous: Bool
}

@MainActor protocol StationCatalog {
    func search(keyword: String, page: Int) -> Result<StationPage, PocketIssue>
    func guide(id: Int32) async -> Result<StationGuide, PocketIssue>
}
@MainActor protocol StationService {
    var officialURL: URL { get }
    func loadCatalog() async -> Result<any StationCatalog, PocketIssue>
}

@MainActor struct StationKitService: StationService {
    private var repository: EStationRepository { UpcPocket.shared.eStation }
    var officialURL: URL { URL(string: repository.officialPortalUrl)! }
    func loadCatalog() async -> Result<any StationCatalog, PocketIssue> {
        do {
            let result = try await repository.loadCatalog()
            guard let catalog = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
            return .success(StationKitCatalog(catalog: catalog, repository: repository))
        } catch { return .failure(.unexpected) }
    }
}
@MainActor private struct StationKitCatalog: StationCatalog {
    let catalog: EStationCatalog
    let repository: EStationRepository
    func search(keyword: String, page: Int) -> Result<StationPage, PocketIssue> {
        let result = catalog.search(keyword: keyword, page: Int32(page))
        guard let value = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
        let items = value.items.map {
            StationItem(id: $0.rowKey, name: $0.name, department: $0.department,
                        access: $0.access.name, ambiguous: $0.idAmbiguous)
        }
        return .success(StationPage(items: items, total: Int(value.total),
                                    page: Int(value.page), hasMore: value.hasMore))
    }
    func guide(id: Int32) async -> Result<StationGuide, PocketIssue> {
        do {
            let result = try await repository.loadGuide(catalog: catalog, rowKey: id)
            guard let g = result.value else { return .failure(PocketIssue(sharedCode: result.error?.name)) }
            let materials = g.materials.map {
                StationMaterial(label: $0.label, value: $0.value, truncated: $0.truncated)
            }
            return .success(StationGuide(
                title: g.title, department: g.department, summary: g.summaryText,
                summaryTruncated: g.summaryTruncated, place: g.handlingPlace, times: g.handlingTimes,
                chargeType: g.chargeType, charge: g.charge,
                formCount: g.formCount.map { Int($0.intValue) }, startNodes: g.startNodes,
                access: g.access.name, externalHost: g.externalHost, materialsState: g.materialsState.name,
                materials: materials, materialsTruncated: g.materialsTruncated,
                ambiguous: g.selectionMayBeAmbiguous
            ))
        } catch { return .failure(.unexpected) }
    }
}

@MainActor @Observable final class EStationModel {
    private let service: any StationService
    private var catalog: (any StationCatalog)?
    private var selectedCatalog: (any StationCatalog)?
    private var catalogGeneration = 0
    private var guideGeneration = 0
    private(set) var page: StationPage?
    private(set) var keyword = ""
    private(set) var loading = false
    private(set) var catalogIssue: PocketIssue?
    private(set) var searchIssue: PocketIssue?
    private(set) var selected: StationItem?
    private(set) var guide: StationGuide?
    private(set) var guideLoading = false
    private(set) var guideIssue: PocketIssue?
    var officialURL: URL { service.officialURL }

    init(service: (any StationService)? = nil) { self.service = service ?? StationKitService() }
    func load() async {
        catalogGeneration += 1
        let generation = catalogGeneration
        loading = true
        catalogIssue = nil
        let result = await service.loadCatalog()
        guard generation == catalogGeneration else { return }
        loading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let newCatalog):
            // Read the current selection after the request returns: search and paging
            // remain available while the new catalog is loading.
            let currentKeyword = keyword
            let currentPage = page?.page ?? 1
            switch newCatalog.search(keyword: currentKeyword, page: 1) {
            case .success(let firstPage):
                let lastPage = min(50, max(1, (max(0, firstPage.total) - 1) / 20 + 1))
                let target = min(max(currentPage, 1), lastPage)
                let resolved = target == 1 ? .success(firstPage) :
                    newCatalog.search(keyword: currentKeyword, page: target)
                guard generation == catalogGeneration, !Task.isCancelled else { return }
                switch resolved {
                case .success(let page):
                    catalog = newCatalog
                    self.page = stamped(page)
                case .failure(let issue): catalogIssue = issue
                }
            case .failure(let issue): catalogIssue = issue
            }
        case .failure(let issue): catalogIssue = issue
        }
    }
    func search(_ query: String, page number: Int = 1) {
        guard (1...50).contains(number) else { return }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard term.unicodeScalars.count <= 40 else {
            searchIssue = .invalidInput
            return
        }
        guard let catalog else {
            keyword = term
            searchIssue = nil
            return
        }
        let targetPage = term == keyword ? number : 1
        switch catalog.search(keyword: term, page: targetPage) {
        case .success(let result):
            keyword = term
            page = stamped(result)
            searchIssue = nil
        case .failure(let issue): searchIssue = issue
        }
    }
    private func stamped(_ source: StationPage) -> StationPage {
        let items = source.items.map {
            StationItem(id: $0.id, name: $0.name, department: $0.department,
                        access: $0.access, ambiguous: $0.ambiguous)
        }
        return StationPage(items: items, total: source.total, page: source.page, hasMore: source.hasMore)
    }

    func open(_ item: StationItem) async {
        guard let catalog, page?.items.contains(where: { $0.identity == item.identity }) == true else { return }
        selected = item
        selectedCatalog = catalog
        await loadGuide(item, from: catalog)
    }

    func retryGuide() async {
        guard let selected, let selectedCatalog else { return }
        await loadGuide(selected, from: selectedCatalog)
    }

    private func loadGuide(_ item: StationItem, from source: any StationCatalog) async {
        guideGeneration += 1
        let generation = guideGeneration
        guide = nil
        guideIssue = nil
        guideLoading = true
        let result = await source.guide(id: item.id)
        guard generation == guideGeneration, selected?.identity == item.identity else { return }
        guideLoading = false
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let value): guide = value
        case .failure(let issue): guideIssue = issue
        }
    }

    func closeGuide() {
        guideGeneration += 1
        selected = nil
        selectedCatalog = nil
        guide = nil
        guideIssue = nil
        guideLoading = false
    }
    func leave() { catalogGeneration += 1; loading = false; closeGuide() }
}
