param($Request)
. (Join-Path $PSScriptRoot 'Get-ProjectLayout.ps1')
$Layout=Get-ProjectLayout
$Url=[string]$Layout.git.url
if ($Url -notmatch '^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$') { throw 'Configure an exact GitHub repository URL.' }
$Gh=(Get-Command gh.exe -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
$Repository=CaptureTool $Gh @('repo','view',$Url,'--json','nameWithOwner,url,isPrivate,defaultBranchRef') $ProjectRoot 'github-repository' @{GH_PROMPT_DISABLED='1'} @(0) 120
$User=CaptureTool $Gh @('api','user','--jq','{login:.login,id:.id,name:.name}') $ProjectRoot 'github-user' @{GH_PROMPT_DISABLED='1'} @(0) 120
@{repository=($Repository.stdout|ConvertFrom-Json);user=($User.stdout|ConvertFrom-Json)}|ConvertTo-Json -Depth 6
