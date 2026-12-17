import Foundation

/// The quiet questions along the bottom of the window. Only the first one is drawn, so where a new one goes decides
/// whether it is seen.
public enum PromptQueue {
    /// The queue with `question` added. One that Play is waiting on goes in front, also when it was already waiting
    /// further back, so the click that raised it shows it (behind another question, Play looked as if it did
    /// nothing). Any other question waits its turn at the end, and one already waiting stays where it is.
    public static func adding<Question: Identifiable>(_ question: Question, inFront: Bool, to queue: [Question]) -> [Question] {
        let waiting = queue.contains { $0.id == question.id }
        guard inFront else { return waiting ? queue : queue + [question] }
        return [question] + queue.filter { $0.id != question.id }
    }
}

/// "Delete X's environment too?", asked when a game is removed and often answered much later, from Messages.
public enum EnvironmentQuestion {
    /// The library entries that run in this environment now. When there are any, the environment is in use again
    /// since the question was put (a store installed into it again brings its games back), and it is not deleted.
    public static func users(of environment: UUID?, among games: [Game]) -> [Game] {
        guard let environment else { return [] }
        return games.filter { $0.prefixID == environment }
    }
}
