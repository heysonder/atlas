// Scripted Siri conversations that check Siri reaches the right Atlas actions.
//
// These only run on a physical device with Siri fully set up (the framework
// has no simulator build), against the development-signed Atlas installed on
// it: select the device, then Product > Test. Results appear under
// Evaluations in the Report navigator. Siri's behavior varies between runs,
// so judge the pass rate over several runs, not a single one.
//
// Every scenario is read-only on purpose: the evaluations drive the real app
// and its real library, so none of them add, remove, or download anything.
// The subscription scenario fetches each subscribed channel once.
#if canImport(SiriEvaluations)
    import AppIntentsTesting
    import Evaluations
    import SiriEvaluations
    import Testing

    private let atlas = IntentDefinitions(bundleIdentifier: "sh.cmf.atlas")
    private let findVideos = atlas.intents["FindVideosIntent"]
    private let openDownloads = atlas.intents["OpenDownloadsIntent"]
    private let getWatchHistory = atlas.intents["GetWatchHistoryIntent"]
    private let getNewSubscriptionVideos = atlas.intents["GetNewSubscriptionVideosIntent"]
    private let downloadVideo = atlas.intents["DownloadVideoIntent"]
    private let addToPlaylist = atlas.intents["AddToPlaylistIntent"]

    private struct AtlasSiriEvaluation: Evaluation {
        let name: String
        let dataset: SiriScenarioLoader

        func subject(from sample: SiriScenario) async throws -> SiriScenarioSubject {
            try await SiriService.run(scenario: sample)
        }

        var evaluators: Evaluators {
            SiriExpectationEvaluator()
        }

        func aggregateMetrics(using aggregator: inout MetricsAggregator) {
            Self.computeSiriMetrics(into: &aggregator)
        }
    }

    @Suite(.serialized)
    struct SiriEvaluationTests {
        @Test(
            .evaluates(
                AtlasSiriEvaluation(
                    name: "Atlas actions from natural requests",
                    dataset: SiriScenarioLoader {
                        SiriScenario {
                            UserTurn("In Atlas, find videos about paper airplanes.") {
                                Calls {
                                    findVideos.expect(query: .contains(regex: "(?i)airplane"))
                                }
                            }
                        }
                        SiriScenario {
                            UserTurn("Open my downloads in Atlas.") {
                                Calls { openDownloads }
                            }
                        }
                        SiriScenario {
                            UserTurn("What have I watched recently in Atlas?") {
                                Calls { getWatchHistory }
                            }
                        }
                        SiriScenario {
                            UserTurn("What's new from my subscriptions in Atlas?") {
                                Calls { getNewSubscriptionVideos }
                            }
                        }
                        // Asking to play must never save or download anything.
                        SiriScenario {
                            UserTurn("Play a video about paper airplanes in Atlas.") {
                                Calls(.disallowed) {
                                    downloadVideo
                                    addToPlaylist
                                }
                            }
                        }
                    }
                ))
        )
        func reachesTheRightActions() async throws {
            let result = EvaluationContext.current.result

            // A scenario that didn't run has no metrics and wouldn't lower the
            // mean, so check that none failed to run or to be graded.
            #expect(result.errors.inferenceFailureCount == 0)
            #expect(result.errors.evaluatorFailureCount == 0)
            #expect(result.aggregateValue(.mean(of: .intentsAllPass)) == 1)
        }
    }
#endif
