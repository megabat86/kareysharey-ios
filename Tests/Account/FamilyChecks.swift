#if FAMILY_TESTS
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private actor Stub: KareyTransport {
    let body: String
    let status: Int
    var requests: [URLRequest] = []
    init(_ body: String = "{}", status: Int = 200) { self.body = body; self.status = status }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        if status == 0 { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), status)
    }
}

// Exercise the production family-add extension without Keychain, Face ID or a network.
@MainActor
final class Session {
    var token: String? = "first.fixture"
    var screenID = UUID()
    var locked = false
    var pets = [PetRef(name: "First", slug: "first")]
    var onRefresh: () -> Void = {}
    var refreshes = 0
    func refreshPets() async { refreshes += 1; onRefresh() }
    func forget() { token = nil }
}

@main
private struct FamilyChecks {
    @MainActor
    static func main() async throws {
        var pet = FamilyPetDraft()
        pet.name = "  Second  "
        pet.breed = "  Terrier  "
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        pet.birthday = calendar.date(from: DateComponents(year: 2020, month: 12, day: 31, hour: 23))
        precondition(pet.slug == "second123120" && pet.alias == "second1220")
        precondition((try? pet.fields()) == nil) // no consent
        pet.agreed = true
        pet.slug = "Second-2"
        pet.alias = "Other"
        let session = Session()
        let screen = session.screenID
        let original = session.token!
        let added = PetRef(name: "Second", slug: "second-2", petID: "stable")
        let stub = Stub(#"{"slug":"second-2","url":"https://example.invalid/second-2","emailAlias":"other"}"#)
        session.onRefresh = { session.pets.append(added) }
        let ok = try await session.addPet(pet, screen: screen, verifyOnly: false, transport: stub)
        precondition(ok && session.refreshes == 1 && session.token == original && session.screenID == screen)
        let calls = await stub.requests
        precondition(calls.count == 1 && calls[0].httpMethod == "POST")
        let request = calls[0]
        precondition(request.url?.absoluteString == "https://kareysharey.com/api/owner/family")
        precondition(request.value(forHTTPHeaderField: "X-Owner-Token") == original)
        precondition(request.value(forHTTPHeaderField: "X-KS-Client") == "ios")
        let fields = try JSONDecoder().decode([String: String].self, from: request.httpBody!)
        precondition(fields == ["name": "Second", "breed": "Terrier", "species": "Dog", "sex": "",
                                "dob": "2020-12-31", "slug": "second-2", "emailAlias": "other"])
        let family = Stub(#"{"pets":[{"name":"First","slug":"first"},{"name":"Second","slug":"second-2","id":"stable"}]}"#)
        let reply = try await API.family(token: original, transport: family)
        precondition(reply.pets == session.pets && reply.pets.last?.petID == "stable")

        do {
            _ = try await session.addPet(pet, screen: screen, verifyOnly: false, transport: stub)
            fatalError("Duplicate address accepted")
        } catch let failure as APIError { precondition(failure.status == 409) }
        session.pets.removeLast()
        session.onRefresh = {}
        var bad = pet
        bad.slug = "bad/address"
        precondition((try? bad.fields()) == nil)
        bad = pet
        bad.name = "  "
        precondition((try? bad.fields()) == nil)
        bad = pet
        bad.birthday = .distantFuture
        precondition((try? bad.fields()) == nil)
        do {
            _ = try await session.addPet(pet, screen: UUID(), verifyOnly: false, transport: stub)
            fatalError("Stale form submitted")
        } catch is CancellationError {}
        let count = await stub.requests.count
        precondition(count == 1)

        let conflict = Stub(#"{"error":"Address already taken"}"#, status: 409)
        do {
            _ = try await session.addPet(pet, screen: screen, verifyOnly: false, transport: conflict)
            fatalError("Server conflict ignored")
        } catch let failure as APIError { precondition(failure.message == "Address already taken") }

        let lost = Stub(status: 0)
        let missing = try await session.addPet(pet, screen: screen, verifyOnly: false, transport: lost)
        precondition(!missing && session.pets.count == 1)
        session.onRefresh = { session.pets.append(added) }
        let recovered = try await session.addPet(pet, screen: screen, verifyOnly: true, transport: lost)
        let posts = await lost.requests.count
        precondition(recovered && posts == 1 && session.token == original)
        session.pets.removeLast()
        session.onRefresh = { session.token = "another.fixture"; session.screenID = UUID() }
        do {
            _ = try await session.addPet(pet, screen: screen, verifyOnly: false, transport: stub)
            fatalError("Stale response accepted")
        } catch is CancellationError {}
        let revoked = Stub(#"{"code":"signed_out"}"#, status: 401)
        do {
            _ = try await session.addPet(pet, screen: session.screenID, verifyOnly: false, transport: revoked)
            fatalError("Signed-out response ignored")
        } catch is CancellationError {}
        precondition(session.token == nil)
        print("Family creation and account isolation checks passed (fixtures only)")
    }
}
#endif
