/// SQL support for tracelens: a privacy-safe SQL shape sanitizer and a
/// recorder that driver adapters use to report database events.
library;

export 'src/recorder.dart'
    show
        SqlRecorder,
        dbCallKind,
        dbTransactionKind,
        dbBatchKind,
        dbCursorKind,
        dbOpenKind,
        sqlShapeDictionary;
export 'src/sanitizer.dart'
    show SqlSanitizer, SqlShape, SqlOperation, normalizerVersion;
export 'src/plan.dart'
    show
        QueryPlan,
        PlanNode,
        PlanOp,
        PlanSource,
        plansIn,
        sanitizePlanDetail,
        sqlPlanDictionary,
        planEncodingVersion,
        maxPlanNodes;
export 'src/probe.dart' show PlanProbe, PlanCaptureStatus, ExplainRunner;
export 'src/rules.dart'
    show
        analyzeSql,
        SqlAnalysis,
        Finding,
        RuleConfig,
        RuleSkip,
        Severity,
        Confidence,
        sqlRulesVersion;
