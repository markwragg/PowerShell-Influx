# These tests deliberately mock only the network calls, so that they check the exact line protocol that is sent.

if (-not $PSScriptRoot) { $PSScriptRoot = Split-Path $MyInvocation.MyCommand.Path -Parent }

$PSVersion = $PSVersionTable.PSVersion.Major
$Root = "$PSScriptRoot\..\"
$Module = 'Influx'

Get-Module $Module | Remove-Module -Force

Import-Module "$Root\$Module" -Force

Describe "Line protocol output PS$PSVersion" {

    InModuleScope Influx {

        BeforeAll {
            $TimeStamp = [datetime]::new(2024, 1, 1, 0, 0, 0, [DateTimeKind]::Utc)
            $Nanoseconds = '1704067200000000000'

            function New-TestMetric ($Measure, $Tags, $Metrics, $TimeStamp) {
                $Metric = @{ PSTypeName = 'Metric'; Measure = $Measure; Tags = $Tags; Metrics = $Metrics }
                if ($TimeStamp) { $Metric.TimeStamp = $TimeStamp }
                [pscustomobject]$Metric
            }

            # The second metric has no tags or timestamp, so must not pick up those of the first.
            $MixedMetrics = @(
                New-TestMetric 'first' @{ Server = 'Host01' } @{ CPU = 1 } $TimeStamp
                New-TestMetric 'second' @{} @{ CPU = 2 }
            )
            $MixedLines = "first,Server=Host01 CPU=1 $Nanoseconds", 'second CPU=2'
        }

        BeforeEach {
            $Sent = [System.Collections.Generic.List[string]]::new()
            Mock Invoke-RestMethod { $Sent.Add($Body) }
            Mock Invoke-UDPSendMethod { $Sent.Add("$Data") }
        }

        Context 'Write-Influx' {

            It 'Should not leave trailing whitespace when there is no timestamp (SingleLineMetrics: <SingleLine>)' -TestCases @(
                @{ SingleLine = $false }
                @{ SingleLine = $true }
            ) {
                param($SingleLine)
                Write-Influx -Measure Web -Tags @{ Server = 'Host01' } -Metrics @{ CPU = 1 } -Database db -SingleLineMetrics:$SingleLine
                $Sent | Should -BeExactly @('Web,Server=Host01 CPU=1')
            }

            It 'Should append the timestamp when there is one (SingleLineMetrics: <SingleLine>)' -TestCases @(
                @{ SingleLine = $false }
                @{ SingleLine = $true }
            ) {
                param($SingleLine)
                Write-Influx -Measure Web -Metrics @{ CPU = 1 } -TimeStamp $TimeStamp -Database db -SingleLineMetrics:$SingleLine
                $Sent | Should -BeExactly @("Web CPU=1 $Nanoseconds")
            }

            It 'Should not carry tags or timestamps over between piped metrics' {
                $MixedMetrics | Write-Influx -Database db
                $Sent | Should -BeExactly $MixedLines
            }

            It 'Should not carry tags or timestamps over between metrics in an array' {
                Write-Influx -InputObject $MixedMetrics -Database db
                $Sent | Should -BeExactly $MixedLines
            }

            It 'Should not write a tag separator when every tag is empty' {
                Write-Influx -Measure Web -Tags @{ Server = '' } -Metrics @{ CPU = 1 } -Database db -WarningAction SilentlyContinue
                $Sent | Should -BeExactly @('Web CPU=1')
            }
        }

        Context 'Write-Influx -Bulk' {

            It 'Should send all metrics in one request' {
                $MixedMetrics | Write-Influx -Database db -Bulk
                $Sent | Should -BeExactly @($MixedLines -join "`n")
            }

            It 'Should not send an empty request when the count is an exact multiple of BulkSize' {
                $MixedMetrics | Write-Influx -Database db -Bulk -BulkSize 1
                $Sent | Should -BeExactly $MixedLines
            }

            It 'Should send the remainder when the count is not a multiple of BulkSize' {
                $MixedMetrics + $MixedMetrics[1] | Write-Influx -Database db -Bulk -BulkSize 2
                $Sent | Should -BeExactly @(($MixedLines -join "`n"), 'second CPU=2')
            }

            It 'Should not send a request when every metric is excluded' {
                New-TestMetric 'Web' @{} @{ CPU = '' } | Write-Influx -Database db -Bulk -ExcludeEmptyMetric
                Should -Invoke Invoke-RestMethod -Exactly -Times 0 -Scope It
            }

            It 'Should not throw or send a request when there is no pipeline input' {
                { @() | Write-Influx -Database db -Bulk } | Should -Not -Throw
                Should -Invoke Invoke-RestMethod -Exactly -Times 0 -Scope It
            }
        }

        Context 'Write-InfluxUDP' {

            It 'Should not carry tags or timestamps over, or leave trailing whitespace' {
                $MixedMetrics | Write-InfluxUDP
                $Sent | Should -BeExactly $MixedLines
            }

            It 'Should not carry over within an array' {
                Write-InfluxUDP -InputObject $MixedMetrics
                $Sent | Should -BeExactly $MixedLines
            }

            It 'Should not write a tag separator when every tag is empty' {
                Write-InfluxUDP -Measure Web -Tags @{ Server = '' } -Metrics @{ CPU = 1 } -WarningAction SilentlyContinue
                $Sent | Should -BeExactly @('Web CPU=1')
            }
        }

        Context 'ConvertTo-InfluxLineString' {

            It 'Should not carry tags or timestamps over between piped metrics' {
                $MixedMetrics | ConvertTo-InfluxLineString | Should -BeExactly $MixedLines
            }
        }
    }
}
