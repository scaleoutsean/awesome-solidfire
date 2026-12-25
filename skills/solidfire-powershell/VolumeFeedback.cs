using System;
using System.Collections.Generic;
using System.Management.Automation;
using System.Management.Automation.Language;
using System.Management.Automation.Subsystem.Feedback;
using System.Text.RegularExpressions;
using System.Threading;

namespace SolidFire.PowerShellExample
{
    public sealed class VolumeFeedback : IFeedbackProvider
    {
        public Guid Id { get; } = new Guid("b78376da-a37b-4b70-a80e-14cb508b46fa");
        public string Name => "SolidFire volume repair";
        public string Description => "Suggest repairs for SolidFire volume parameter binding failures.";
        public FeedbackTrigger Trigger => FeedbackTrigger.Error;

        public static CommandAst FindCommand(string line, ErrorRecord error)
        {
            if (error?.Exception is not ParameterBindingException binding ||
                error.InvocationInfo?.MyCommand?.ModuleName != "SolidFire.Core" ||
                string.IsNullOrWhiteSpace(line) || line.IndexOfAny(new[] { '\r', '\n', '\x1b' }) >= 0)
                return null;

            var ast = Parser.ParseInput(line, out var tokens, out var errors);
            if (errors.Length != 0 || Array.Exists(tokens, t => t.Text == "--%") ||
                ast.EndBlock?.Statements.Count != 1 ||
                ast.EndBlock.Statements[0] is not PipelineAst pipeline ||
                pipeline.PipelineElements.Count != 1 ||
                pipeline.PipelineElements[0] is not CommandAst command ||
                command.InvocationOperator != TokenKind.Unknown || command.Redirections.Count != 0 ||
                command.Extent.Text != line.Trim() ||
                command.Find(a => a is ScriptBlockExpressionAst ||
                    a is SubExpressionAst || a is ParenExpressionAst ||
                    a is VariableExpressionAst variable && variable.Splatted, true) != null)
                return null;

            var name = command.GetCommandName();
            if (!string.Equals(name, "Get-SFVolume", StringComparison.OrdinalIgnoreCase) &&
                !string.Equals(name, "Set-SFVolume", StringComparison.OrdinalIgnoreCase))
                return null;

            if (!string.Equals(name, error.InvocationInfo.MyCommand.Name, StringComparison.OrdinalIgnoreCase))
                return null;

            var errorId = error.FullyQualifiedErrorId.Split(',')[0];
            var typo = errorId == "NamedParameterNotFound" &&
                string.Equals(binding.ParameterName, "VolumID", StringComparison.OrdinalIgnoreCase);
            // Set-SFVolume has positional parameter sets that can mask the unknown parameter error.
            var maskedTypo = errorId == "AmbiguousPositionalParameterNoName" &&
                string.Equals(name, "Set-SFVolume", StringComparison.OrdinalIgnoreCase) &&
                command.Find(a => a is CommandParameterAst parameter &&
                    string.Equals(parameter.ParameterName, "VolumID", StringComparison.OrdinalIgnoreCase), false) != null;
            var badId = (errorId == "ParameterArgumentTransformationError" || errorId == "CannotConvertArgumentNoMessage") &&
                string.Equals(binding.ParameterName, "VolumeID", StringComparison.OrdinalIgnoreCase);
            if (typo || maskedTypo || badId)
                return command;

            return null;
        }

        public FeedbackItem GetFeedback(FeedbackContext context, CancellationToken cancellationToken)
        {
            if (cancellationToken.IsCancellationRequested || FindCommand(context.CommandLine, context.LastError) == null)
                return null;

            return new FeedbackItem(
                "SolidFire volume parameter could not bind.",
                new List<string> { "Press F12 at an empty prompt to review a possible correction." });
        }
    }
}
