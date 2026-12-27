import Foundation

extension ChaoxingModel {
    func validInterval(now: Date? = nil) -> Bool {
        guard let detail, let start = selectedStart, let end = selectedEnd else { return false }
        return ChaoxingSeatTimes.endOptions(detail: detail, start: start, date: selectedDate, now: now ?? clock())
            .contains(end)
    }

    func canConfirm(now: Date? = nil) -> Bool {
        guard let detail,
              !detail.needVerify,
              validInterval(now: now),
              detail.hasCompleteSeats,
              !reserving,
              !querying,
              !reservationUnknown,
              !reservationSucceeded,
              usedSeatsLoaded,
              let seat = selectedSeat,
              !detail.disabledSeatNums.contains(seat),
              !usedSeats.contains(seat),
              detail.places.contains(where: { $0.seatNum == seat }) else {
            return false
        }
        return true
    }

    func searchSeats() async {
        guard !querying else { return }
        await queryUsedSeats()
    }

    func queryUsedSeats() async {
        guard validInterval(), let detail, let start = selectedStart, let end = selectedEnd else {
            invalidateQuery()
            applyLegalTimes()
            return
        }
        invalidateQuery()
        beginUsedSeatsQuery()
        let key = currentKey()

        do {
            guard let activeSession = session,
                  activeSession.authorizationToken.isValid(),
                  detail.hasCompleteSeats,
                  !detail.closed else {
                throw ChaoxingError.protocolError("座位集合不完整")
            }
            let used = try await client.usedSeatNums(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: detail.roomId,
                startMinute: start,
                endMinute: end,
                date: key.date
            )
            let validNums = Set(detail.places.map(\.seatNum))
            guard used.isSubset(of: validNums) else {
                throw ChaoxingError.protocolError("座位集合已变化")
            }
            guard currentKey() == key, activeSession.authorizationToken.isValid() else { return }
            finishUsedSeatsQuery(used: used)
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if currentKey() == key { expireSession() }
        } catch {
            if currentKey() == key {
                failUsedSeatsQuery(message: "查询失败，请重试。")
            }
        }
    }

    func selectSeat(_ seatNum: String) {
        guard hasSession,
              !reserving,
              !reservationSucceeded,
              usedSeatsLoaded,
              !querying,
              let detail,
              !detail.disabledSeatNums.contains(seatNum),
              !usedSeats.contains(seatNum),
              detail.places.contains(where: { $0.seatNum == seatNum }) else {
            return
        }
        let nextSeat = selectedSeat == seatNum ? nil : seatNum
        updateSelectedSeat(nextSeat)
        if let target = nextSeat {
            Task { await loadUsedTimes(for: target, roomID: detail.roomId) }
        }
    }

    func reserveSelected() async {
        let key = currentKey()
        guard let activeSession = session,
              activeSession.authorizationToken.isValid(),
              let scope = currentPendingScope(
                  accountRevision: activeSession.accountRevision,
                  kind: key.kind,
                  date: key.date
              ),
              pendingUnknownSubmissions[scope] == nil,
              let roomDetail = detail,
              let start = selectedStart,
              let end = selectedEnd,
              let seat = selectedSeat,
              canConfirm(),
              currentKey() == key else {
            return
        }

        beginReservation()
        var postStarted = false
        let pendingCandidate = ChaoxingPendingSubmission(
            roomId: roomDetail.roomId,
            roomName: roomDetail.name,
            seatNum: seat,
            startMinute: start,
            endMinute: end,
            message: ChaoxingSeatTimes.unknownSubmissionMessage
        )

        func selectionStillMatches() -> Bool {
            session?.id == activeSession.id &&
                activeSession.authorizationToken.isValid() &&
                pendingUnknownSubmissions[scope] == nil &&
                currentKey() == key &&
                selectedSeat == seat &&
                validInterval()
        }

        do {
            let freshDetail = try await client.seatRoomDetail(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                date: key.date
            )
            if freshDetail.needVerify {
                if currentKey() == key {
                    replaceDetailDuringReservation(freshDetail)
                    cancelReservationInProgress()
                }
                return
            }
            guard selectionStillMatches(),
                  canConfirmAfterPreflight(freshDetail, seatNum: seat) else {
                if currentKey() == key {
                    finishReservationRuleMismatch(message: "座位或时间规则已变化，请重新选择。")
                }
                return
            }

            let freshUsed = try await client.usedSeatNums(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                startMinute: start,
                endMinute: end,
                date: key.date
            )
            guard selectionStillMatches() else {
                if currentKey() == key { cancelReservationInProgress() }
                return
            }
            let validNums = Set(freshDetail.places.map(\.seatNum))
            guard freshUsed.isSubset(of: validNums) else {
                throw ChaoxingError.protocolError("座位集合已变化")
            }
            if freshUsed.contains(seat) {
                finishReservationConflict(
                    updatedDetail: freshDetail,
                    updatedUsed: freshUsed,
                    message: "座位状态已变化，请重新选择。"
                )
                return
            }

            replaceDetailDuringReservation(freshDetail)
            let outcome = try await client.submitReservation(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomDetail.roomId,
                date: key.date,
                startMinute: start,
                endMinute: end,
                seatNum: seat,
                beforePost: { @MainActor in
                    let ok = self.session?.id == activeSession.id &&
                        activeSession.authorizationToken.isValid() &&
                        self.pendingUnknownSubmissions[scope] == nil &&
                        self.currentKey() == key &&
                        self.selectedSeat == seat &&
                        self.validInterval()
                    if ok { postStarted = true }
                    return ok
                }
            )
            guard currentKey() == key, selectedSeat == seat, activeSession.authorizationToken.isValid() else {
                return
            }
            applyReservationOutcome(outcome, scope: scope, pendingCandidate: pendingCandidate)
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if currentKey() == key { expireSession() }
        } catch {
            guard currentKey() == key else { return }
            finishReservationFailure(
                postStarted: postStarted,
                scope: scope,
                pendingCandidate: pendingCandidate
            )
        }
    }

    func loadUsedTimes(for seatNum: String, roomID: Int) async {
        guard let activeSession = session, activeSession.authorizationToken.isValid() else { return }
        let key = currentKey()
        let gen = usedTimesGeneration
        beginUsedTimesQuery()
        do {
            let intervals = try await client.usedTimes(
                kind: key.kind,
                cookieHeader: activeSession.cookieHeader,
                roomId: roomID,
                seatNum: seatNum,
                date: key.date
            )
            guard gen == usedTimesGeneration,
                  currentKey() == key,
                  activeSession.authorizationToken.isValid(),
                  selectedSeat == seatNum else { return }
            finishUsedTimesQuery(intervals)
        } catch is CancellationError {
            return
        } catch ChaoxingError.sessionExpired {
            if gen == usedTimesGeneration && currentKey() == key { expireSession() }
        } catch {
            guard gen == usedTimesGeneration,
                  currentKey() == key,
                  selectedSeat == seatNum else { return }
            failUsedTimesQuery(message: "已占时段读取失败")
        }
    }

    private func canConfirmAfterPreflight(_ freshDetail: ChaoxingSeatRoomDetail, seatNum: String) -> Bool {
        let now = clock()
        guard !freshDetail.needVerify,
              let start = selectedStart, let end = selectedEnd,
              ChaoxingSeatTimes.endOptions(detail: freshDetail, start: start, date: selectedDate, now: now).contains(end),
              freshDetail.hasCompleteSeats,
              !freshDetail.disabledSeatNums.contains(seatNum),
              freshDetail.places.contains(where: { $0.seatNum == seatNum }) else {
            return false
        }
        return true
    }
}
