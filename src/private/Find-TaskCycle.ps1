# Returns the names along the first circular dependency, such as A, B, A. Returns nothing if there is none.
function Find-TaskCycle {
    param ([System.Collections.Specialized.OrderedDictionary]$Tasks)

    $done = [System.Collections.Generic.HashSet[string]]::new()
    foreach ($root in $Tasks.Keys) {
        # The path from the root, with the position of the next dependency to visit for each task on it
        $path = [System.Collections.Generic.List[string]]::new()
        $next = [System.Collections.Generic.List[int]]::new()
        if (!$done.Contains($root)) { $path.Add($root); $next.Add(0) }

        while ($path.Count) {
            $last = $path.Count - 1
            $dependencies = $Tasks[$path[$last]].DependsOn
            if ($next[$last] -ge $dependencies.Count) {
                $null = $done.Add($path[$last])
                $path.RemoveAt($last)
                $next.RemoveAt($last)
                continue
            }

            $name = $dependencies[$next[$last]]
            $next[$last]++
            $start = $path.IndexOf($name)
            if ($start -ge 0) { return @($path.GetRange($start, $path.Count - $start)) + $name }
            if (!$done.Contains($name)) { $path.Add($name); $next.Add(0) }
        }
    }
}
