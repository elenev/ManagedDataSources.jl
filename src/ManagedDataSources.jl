"""
    ManagedDataSources

A Julia package providing a unified abstraction layer for managing data sources
across different locations (local files, APIs, WRDS, FRED) and formats (CSV, JSON, fixed-width).

# Exports
- Data Locations: `LocalDataLocation`, `APIDataLocation`, `WRDSDataLocation`, `FREDDataLocation`
- WRDS Recipes: `TableRecipe`, `QueryRecipe`
- Data Formats: `CSVFormat`, `JSONFormat`, `FixedWidthFormat`
- Data Sources: `FormattedDataSource`, `DataSource`, `LinkedDataSource`
- Functions: `load`, `save`
"""
module ManagedDataSources

using HTTP
using CSV
using JSON3
using DataFrames
using WRDS
using FRED

# Exports - only what's actually used
export LocalDataLocation, CSVFormat, FormattedDataSource
export WRDSDataLocation, TableRecipe, QueryRecipe
export FREDDataLocation
export DataSource, LinkedDataSource
export load, save

#==============================================================================#
# Data Locations
#==============================================================================#

"""
    AbstractDataLocation

Abstract base type for all data location types.

Subtypes must implement:
- `load(loc)` or `with_stream(f, loc)` for reading
- `with_write_stream(f, loc)` for writing (optional)
"""
abstract type AbstractDataLocation end

load(dl::AbstractDataLocation) = error("load not implemented for $(typeof(dl))")
with_write_stream(f::Function, dl::AbstractDataLocation) = error("save not implemented for $(typeof(dl))")

#------------------------------------------------------------------------------#
# API Data Location
#------------------------------------------------------------------------------#

"""
    APIDataLocation(endpoint::String, [headers::Dict{String,String}])

A data location representing an HTTP API endpoint.

# Arguments
- `endpoint`: The URL to fetch data from
- `headers`: Optional HTTP headers (defaults to a User-Agent header)

# Example
```julia
loc = APIDataLocation("https://api.example.com/data")
```
"""
struct APIDataLocation <: AbstractDataLocation
    endpoint::String
    headers::Dict{String,String}
end
APIDataLocation(endpoint::String) = APIDataLocation(endpoint, Dict("User-Agent" => "Julia HTTP.jl"))

function with_stream(f::Function, dl::APIDataLocation)
    response = retry(HTTP.get, delays=ExponentialBackOff(n=3))(dl.endpoint, headers=dl.headers)

    if response.status == 200
        f(IOBuffer(response.body))
    else
        error("Failed to fetch data: $(response.status)")
    end
end

#------------------------------------------------------------------------------#
# WRDS Data Location
#------------------------------------------------------------------------------#

"""
    AbstractWRDSRecipe

Abstract base type for WRDS data retrieval recipes.
"""
abstract type AbstractWRDSRecipe end

"""
    TableRecipe(; dataset, table, columns=String[], limit=100_000)

A recipe for retrieving a WRDS table.

# Arguments
- `dataset`: The WRDS dataset name (e.g., "crsp_a_treasuries")
- `table`: The table name within the dataset
- `columns`: Optional list of columns to retrieve (empty = all columns)
- `limit`: Maximum number of rows to retrieve

# Example
```julia
recipe = TableRecipe(
    dataset="crsp_a_treasuries",
    table="tfz_mth_rf",
    columns=["mcaldt", "kytreasnox", "tmytm"]
)
```
"""
@kwdef struct TableRecipe <: AbstractWRDSRecipe
    dataset::String
    table::String
    columns::Vector{String} = String[]
    limit::Int = 100_000
end

function _load_wrds(recipe::TableRecipe, settings::WRDS.WRDSConnectionSettings)
    if !isempty(recipe.columns)
        kwargs = (; columns=recipe.columns)
    else
        kwargs = (; )
    end
    data = DataFrame(WRDS.get_table(settings, recipe.dataset, recipe.table;
        limit=recipe.limit, kwargs...))
    return data
end

"""
    QueryRecipe(query::String)

A recipe for executing a custom SQL query on WRDS.

# Arguments
- `query`: The SQL query string to execute

# Example
```julia
recipe = QueryRecipe("SELECT * FROM crsp.dsf WHERE date > '2020-01-01' LIMIT 1000")
```
"""
struct QueryRecipe <: AbstractWRDSRecipe
    query::String
end

function _load_wrds(recipe::QueryRecipe, settings::WRDS.WRDSConnectionSettings)
    data = DataFrame(WRDS.raw_sql(settings, recipe.query))
    return data
end

"""
    WRDSDataLocation(recipe::AbstractWRDSRecipe, [settings])
    WRDSDataLocation(recipe::AbstractWRDSRecipe)

A data location for WRDS database access.

# Arguments
- `recipe`: A `TableRecipe` or `QueryRecipe` specifying what data to retrieve
- `settings`: Optional WRDS connection settings (defaults to `WRDSConnectionSettings()`)

# Example
```julia
recipe = TableRecipe(dataset="crsp_a_treasuries", table="tfz_mth_rf")
loc = WRDSDataLocation(recipe)
```
"""
struct WRDSDataLocation{R<:AbstractWRDSRecipe} <: AbstractDataLocation
    settings::WRDS.WRDSConnectionSettings
    recipe::R
end
WRDSDataLocation(r::AbstractWRDSRecipe) = WRDSDataLocation(WRDS.WRDSConnectionSettings(), r)

function load(loc::WRDSDataLocation)
    data = _load_wrds(loc.recipe, loc.settings)
    return DataFrame(data)
end

#------------------------------------------------------------------------------#
# FRED Data Location
#------------------------------------------------------------------------------#

"""
    FREDDataLocation(series_id::String, [api_key::String])

A data location for FRED (Federal Reserve Economic Data) API access.

# Arguments
- `series_id`: The FRED series identifier (e.g., "DGS10" for 10-year Treasury)
- `api_key`: Optional API key (defaults to `ENV["FRED_API_KEY"]`)

# Example
```julia
loc = FREDDataLocation("DGS10")
```
"""
struct FREDDataLocation <: AbstractDataLocation
    series_id::String
    api_key::String
end
FREDDataLocation(series_id::String) = FREDDataLocation(series_id, get(ENV, "FRED_API_KEY", ""))

function load(loc::FREDDataLocation)
    isempty(loc.api_key) && throw(ArgumentError(
        "No FRED API key: pass one to FREDDataLocation or set the FRED_API_KEY environment variable"))
    conn = FREDConnection(api_key=loc.api_key)
    return get_fred_data(conn, loc.series_id)
end

#------------------------------------------------------------------------------#
# Local Data Location
#------------------------------------------------------------------------------#

"""
    LocalDataLocation(filepath::String)

A data location representing a local file.

# Arguments
- `filepath`: The path to the local file

# Example
```julia
loc = LocalDataLocation("data/myfile.csv")
```
"""
struct LocalDataLocation <: AbstractDataLocation
    filepath::String
end

function with_stream(f::Function, dl::LocalDataLocation)
    open(dl.filepath, "r") do io
        f(io)
    end
end

function with_write_stream(f::Function, dl::LocalDataLocation)
    # Use a temp file for atomic writing
    tmp_path = dl.filepath * ".tmp"
    open(tmp_path, "w") do io
        f(io)
    end
    # If we reached here without error, move the temp file to the final destination
    mv(tmp_path, dl.filepath; force=true)
end

#------------------------------------------------------------------------------#
# Location Traits
#------------------------------------------------------------------------------#

"""
    LocationTrait

Abstract type for location traits that describe properties of data locations.
"""
abstract type LocationTrait end

"""Indicates a remote data location (requires network access)."""
struct RemoteLocationTrait <: LocationTrait end

"""Indicates a local data location (file system access only)."""
struct LocalLocationTrait <: LocationTrait end

"""Indicates unknown location type."""
struct UnknownLocationTrait <: LocationTrait end

is_remote(::Type{<:AbstractDataLocation}) = UnknownLocationTrait()
is_remote(::Type{<:APIDataLocation}) = RemoteLocationTrait()
is_remote(::Type{<:WRDSDataLocation}) = RemoteLocationTrait()
is_remote(::Type{<:LocalDataLocation}) = LocalLocationTrait()

#==============================================================================#
# Data Formats
#==============================================================================#

"""
    AbstractDataFormat

Abstract base type for all data format types.

Subtypes must implement:
- `format_stream(buf, fmt)` for reading
- `save_to_stream(buf, data, fmt)` for writing (optional)
"""
abstract type AbstractDataFormat end

format_stream(buf, ::AbstractDataFormat) = error("format_stream not implemented for data format $(typeof(buf))")

"""
    CSVFormat()

A data format for CSV (Comma-Separated Values) files.

# Example
```julia
fmt = CSVFormat()
```
"""
struct CSVFormat <: AbstractDataFormat end
format_stream(buf, ::CSVFormat) = CSV.read(buf, DataFrame)
save_to_stream(buf, data::DataFrame, ::CSVFormat) = CSV.write(buf, data)

"""
    JSONFormat()

A data format for JSON files.

# Example
```julia
fmt = JSONFormat()
```
"""
struct JSONFormat <: AbstractDataFormat end
format_stream(buf, ::JSONFormat) = DataFrame(JSON3.read(buf))
save_to_stream(buf, data::DataFrame, ::JSONFormat) = JSON3.write(buf, data)

"""
    FixedWidthFormat(mapping)

A data format for fixed-width text files.

# Arguments
- `mapping`: A dictionary or named tuple mapping column names to column positions (UnitRange or Int)

# Example
```julia
fmt = FixedWidthFormat((name=1:20, age=21:23, city=24:50))
```
"""
struct FixedWidthFormat{M} <: AbstractDataFormat
    mapping::M
end

function format_stream(buf, fmt::FixedWidthFormat)
    col_names = collect(keys(fmt.mapping))
    col_values = collect(values(fmt.mapping))
    if eltype(col_values) <: UnitRange
        col_starts = [first(r) for r in col_values]
    elseif eltype(col_values) <: Int
        col_starts = col_values
    else
        error("Invalid mapping values in FixedWidthFormat")
    end

    return CSV.read(buf, DataFrame,
                header=col_names,
                fixedwidths=col_starts)
end
save_to_stream(buf, data::DataFrame, ::FixedWidthFormat) = error("save_to_stream not implemented for FixedWidthFormat")

#==============================================================================#
# Data Sources
#==============================================================================#

"""
    AbstractDataSource

Abstract base type for all data source types.

Subtypes must implement:
- `load(ds)` for reading
- `save(ds, data)` for writing (optional)
- `location(ds)` to get the underlying location
"""
abstract type AbstractDataSource end

load(ds::AbstractDataSource) = error("load not implemented for data source $(typeof(ds))")
save(ds::AbstractDataSource, data) = error("save not implemented for data source $(typeof(ds))")
location(ds::AbstractDataSource) = error("location not implemented for data source $(typeof(ds))")

"""
    FormattedDataSource(location, format)

A data source that combines a location with a format for reading and writing.

# Arguments
- `location`: An `AbstractDataLocation` specifying where data is stored
- `format`: An `AbstractDataFormat` specifying how data is encoded

# Example
```julia
ds = FormattedDataSource(LocalDataLocation("data.csv"), CSVFormat())
df = load(ds)
save(ds, df)
```
"""
struct FormattedDataSource{L<:AbstractDataLocation,F<:AbstractDataFormat} <: AbstractDataSource
    location::L
    format::F
end

location(ds::FormattedDataSource) = ds.location

function load(ds::FormattedDataSource)
    return with_stream(ds.location) do io
        format_stream(io, ds.format)
    end
end

function save(ds::FormattedDataSource, data)
    with_write_stream(ds.location) do io
        save_to_stream(io, data, ds.format)
    end
    return true
end

"""
    DataSource(location)

A simple data source wrapping a location that handles its own formatting (e.g., WRDS, FRED).

# Arguments
- `location`: An `AbstractDataLocation` that implements `load` directly

# Example
```julia
ds = DataSource(WRDSDataLocation(recipe))
df = load(ds)
```
"""
struct DataSource{L<:AbstractDataLocation} <: AbstractDataSource
    location::L
end

location(ds::DataSource) = ds.location
load(ds::DataSource) = load(ds.location)
save(ds::DataSource, data) = error("cannot save to un-formatted data source $(typeof(ds))")

"""
    LinkedDataSource(remote_datasource, local_datasource)

A data source that links a remote source with a local cache.

When loading, data is read from the local cache by default. With `refresh=true`,
data is fetched from the remote source and saved to the local cache.

# Arguments
- `remote_datasource`: The primary data source (typically remote)
- `local_datasource`: The local cache (must use `LocalDataLocation`)

# Example
```julia
remote = DataSource(WRDSDataLocation(recipe))
local_cache = FormattedDataSource(LocalDataLocation("cache.csv"), CSVFormat())
linked = LinkedDataSource(remote, local_cache)

# Load from cache
df = load(linked)

# Refresh from remote
df = load(linked; refresh=true)
```
"""
struct LinkedDataSource{DS<:AbstractDataSource, LS<:AbstractDataSource} <: AbstractDataSource
    remote_datasource::DS
    local_datasource::LS

    function LinkedDataSource(rds::DS, lds::LS) where {DS<:AbstractDataSource, LS<:AbstractDataSource}
        if !isa(location(lds), LocalDataLocation)
            error("Local data source must have a LocalDataLocation.")
        end
        return new{DS, LS}(rds, lds)
    end
end

function load(linkds::LinkedDataSource; refresh=false)
    if refresh
        df = load(linkds.remote_datasource)
        save(linkds.local_datasource, df)
        return df
    else
        df = load(linkds.local_datasource)
    end
    return df
end

end # module
