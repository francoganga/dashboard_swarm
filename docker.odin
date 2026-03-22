package main

import "core:time"
import "core:fmt"
import "core:encoding/json"
import "vendor:curl"
import "base:runtime"
import "core:log"
import "core:strings"
import "core:sync"



Service :: struct {
    ID: string,
    CreatedAt: string,
    UpdatedAt: string,
    Spec: struct {
        Name: string,
        Labels: map[string]string
    },

    tasks: [dynamic]Task
}

Task :: struct {
    ID: string,
    ServiceID: string,
    Status: struct {
      Timestamp: string,
      State: string,
      Message: string,
      Err: string,
      ContainerStatus: struct {
        ContainerID: string,
        PID: int,
        ExitCode: int
      },
    },
}

write_fn :: proc "c" (buffer: [^]u8, size: uint, nitems: uint, outstream: rawptr) -> uint {
    context = runtime.default_context()
    total := size * nitems

    buf := cast(^[dynamic]u8)(outstream)

    data := buffer[:total]

    append(&(buf^), ..data[:])


    return total
}

encode_query :: proc(query: map[string]string) -> strings.Builder {

    fmt.printf("query=%v\n", query)
    query_buf := strings.builder_make()

    if query != nil {

        count := 0

        for param, value in query {

            if count > 0 {
                strings.write_string(&query_buf, "&")
            }

            fmt.sbprintf(&query_buf, "%s=%s", param, value)

            count += 1
        }
    }

    return query_buf

}

get_request :: proc(url: string, query: map[string]string = nil) -> []u8 {
    handle := curl.easy_init()
    log.assertf(handle != nil, "Curl initialisation failed to create handle")
    defer curl.easy_cleanup(handle)

    response := make([dynamic]u8, 0)

    url_buf := strings.builder_make()

    strings.write_string(&url_buf, url)

    if query != nil {
        encoded_query := encode_query(query)

        strings.write_rune(&url_buf, '?')
        strings.write_string(&url_buf, strings.to_string(encoded_query))
        strings.builder_destroy(&encoded_query)
    }


    fmt.printf("%s\n", strings.to_string(url_buf))

    // Set options
    curl.easy_setopt(handle, .URL, strings.to_cstring(&url_buf))
    curl.easy_setopt(handle, .WRITEFUNCTION, write_fn)
    curl.easy_setopt(handle, .WRITEDATA, &response)

    // Perform request
    res := curl.easy_perform(handle)
    if res != .E_OK {
        log.assertf(res == .E_OK, "Curl initialisation failed: {}", curl.easy_strerror(res))
    }

    return response[:]
}


fetch_services :: proc () -> []Service {

    handle := curl.easy_init()
    log.assertf(handle != nil, "Curl initialisation failed to create handle")
    defer curl.easy_cleanup(handle)

    response := make([dynamic]u8, 0)


    // Set options
    curl.easy_setopt(handle, .URL, "localhost:23750/services")
    curl.easy_setopt(handle, .WRITEFUNCTION, write_fn)
    curl.easy_setopt(handle, .WRITEDATA, &response)

    // Perform request
    res := curl.easy_perform(handle)
    if res != .E_OK {
        fmt.println("Request failed:", curl.easy_strerror(res))
        return nil
    }

    services := [dynamic]Service{}

    err := json.unmarshal_any(response[:], &services)

    if err != nil {
        fmt.printf("error json: %v\n", err)
    }

    return services[:]
}

fetch_stacks :: proc() -> ([]Service, []string) {
    data := get_request("localhost:23750/services")

    services := [dynamic]Service{}

    err := json.unmarshal_any(data, &services)
    assert(err == nil)

    stacks_unique := make(map[string]bool)

    for service in services {
        stacks_unique[service.Spec.Labels["com.docker.stack.namespace"]] = true
    }

    stacks := [dynamic]string{}

    for s in stacks_unique {
        append(&stacks, s)
    }

    return services[:], stacks[:]
}

fetch_service_tasks :: proc(app_state: ^AppState, service_names: []string) {

    handle := curl.easy_init()
    log.assertf(handle != nil, "Curl initialisation failed to create handle")
    defer curl.easy_cleanup(handle)

    query := make(map[string]string)

    buf := strings.builder_make(context.temp_allocator)

    for name, i in service_names {
        strings.write_rune(&buf, '"')
        strings.write_string(&buf, name)
        strings.write_rune(&buf, '"')

        if i < len(service_names) -1 {
            strings.write_rune(&buf, ',')
        }
    }

    query["filters"] = fmt.tprintf(`{{"service":[%s]}}`, strings.to_string(buf))

    data := get_request("localhost:23750/tasks", query)

    tasks := [dynamic]Task{}

    err := json.unmarshal_any(data, &tasks)

    if err != nil {
        fmt.printf("error json: %v\n", err)
        return
    }


    sync.mutex_lock(&app_state.mutex)

    for task in tasks {
        for &service in app_state.stack_selected_services {
            if task.ServiceID == service.ID {
                append(&service.tasks, task)
            }
        }
    }

}

fetch_stack_services :: proc(stack_name: string) -> []Service {

    handle := curl.easy_init()
    log.assertf(handle != nil, "Curl initialisation failed to create handle")
    defer curl.easy_cleanup(handle)

    query := make(map[string]string)

    query["filters"] = fmt.tprintf(`{{"label":["com.docker.stack.namespace=%s"]}}`, stack_name)

    data := get_request("localhost:23750/services", query)

    services := [dynamic]Service{}

    err := json.unmarshal_any(data, &services)

    if err != nil {
        fmt.printf("error json: %v\n", err)
        return nil
    }

    return services[:]
}

