// @ts-check
import cloneDeep from "clone-deep"
import CommandsPool from "./commands-pool.js" // eslint-disable-line sort-imports
import {digg} from "diggerize"
import * as inflection from "inflection" // eslint-disable-line sort-imports
import {incorporate} from "incorporator"
import Result from "./result.js" // eslint-disable-line sort-imports
import uniqunize from "uniqunize"

/**
 * @template {typeof import("./base-model.js").default} MC
 * @typedef {InstanceType<MC>} ModelOf
 */

/** @typedef {Record<string, string | string[] | Record<string, string | string[]>>} PreloadMap */
/** @typedef {string | string[] | PreloadMap} PreloadValue */
/** @typedef {Record<string, string | number | boolean | null | Array<string | number | boolean | null>>} CollectionSearchParamMap */
/** @typedef {CollectionSearchParamMap | string[]} CollectionSearchParams */
/**
 * Ransack accepts nested groups and named arguments for custom scopes as hashes.
 *
 * @typedef {{[key: string]: CollectionSearchParamMap[string] | CollectionRansackParams}} CollectionRansackParams
 */
/**
 * @typedef {(
 *   string |
 *   number |
 *   boolean |
 *   null |
 *   Array<string | [string, string]> |
 *   PreloadValue |
 *   CollectionRansackParams |
 *   CollectionSearchParams |
 *   Record<string, string[]>
 * )} QueryParamValue
 */
/** @typedef {Record<string, QueryParamValue>} QueryParamValueMap */
/**
 * @typedef {object} CollectionResponseMeta
 * @property {number} count
 * @property {number} currentPage
 * @property {number} perPage
 * @property {number} totalCount
 * @property {number} totalPages
 */
/**
 * @template {typeof import("./base-model.js").default} MC
 * @typedef {object} CollectionResponse
 * @property {Array<ModelOf<MC>>} collection
 * @property {CollectionResponseMeta} meta
 */
/**
 * @template {typeof import("./base-model.js").default} MC
 * @typedef {object} ResultArgs
 * @property {ApiMakerCollection<MC>} collection
 * @property {Array<ModelOf<MC>>} models
 * @property {CollectionResponse<MC>} response
 */

/**
 * @template {typeof import("./base-model.js").default} MC
 * @typedef {object} CollectionArgsType
 * @property {import("./base-model.js").default} [model]
 * @property {MC} modelClass
 * @property {string} [reflectionName]
 */

/**
 * @typedef {object} QueryArgsType
 * @property {Record<string, string[]>} [abilities]
 * @property {string} [accessibleBy]
 * @property {boolean} [count]
 * @property {boolean} [distinct]
 * @property {Array<string | [string, string]>} [groupBy]
 * @property {number} [limit]
 * @property {number} [page]
 * @property {string} [pageKey]
 * @property {QueryParamValueMap} [params]
 * @property {number} [per]
 * @property {string} [perKey]
 * @property {PreloadValue} [preload]
 * @property {CollectionRansackParams} [ransack]
 * @property {CollectionSearchParams} [search]
 * @property {string} [searchKey]
 * @property {Record<string, string[]>} [select]
 * @property {Record<string, string[]>} [selectColumns]
 */

/** @template {typeof import("./base-model.js").default} MC */
export default class ApiMakerCollection {
  static apiMakerType = "Collection"

  /**
   * @param {CollectionArgsType<MC>} args
   * @param {QueryArgsType} queryArgs
   */
  constructor(args, queryArgs = {}) {
    if (!args.modelClass) throw new Error(`No modelClass given in ${Object.keys(args).join(", ")}`)

    this.queryArgs = queryArgs
    this.args = args
  }

  /**
   * @param {Record<string, string[]>} originalAbilities
   * @returns {this}
   */
  abilities(originalAbilities) {
    const newAbilities = /** @type {Record<string, string[]>} */ ({})

    for (const originalAbilityName in originalAbilities) {
      const newModelName = inflection.underscore(originalAbilityName)
      const newValues = []
      const originalValues = originalAbilities[originalAbilityName]

      for (const originalAbilityName of originalValues) {
        const newAbilityName = inflection.underscore(originalAbilityName)
        newValues.push(newAbilityName)
      }

      newAbilities[newModelName] = newValues
    }

    return this._merge({abilities: newAbilities})
  }

  /**
   * @param {string} abilityName
   * @returns {this}
   */
  accessibleBy(abilityName) {
    return this._merge({accessibleBy: inflection.underscore(abilityName)})
  }

  /** @returns {Promise<number>} */
  async count() {
    const response = await this.clone()
      ._merge({count: true})
      ._response()

    return digg(response, "count")
  }

  /** @returns {this} */
  distinct() {
    return this._merge({distinct: true})
  }

  /**
   * @param {function(import("./base-model.js").default) : void} callback
   * @returns {Promise<void>}
   */
  async each(callback) {
    const array = await this.toArray()

    for (const model in array) {
      callback.call(model)
    }
  }

  /**
   * @param {...string} keys
   * @returns {this}
   */
  except(...keys) {
    for (const key of keys) {
      if (key == "page") {
        delete this.queryArgs[key]
      } else {
        throw new Error(`Unhandled key: ${key}`)
      }
    }

    return this
  }

  /** @returns {Promise<ModelOf<MC> | undefined>} */
  async first() {
    const models = await this.toArray()
    return models[0]
  }

  /**
   * @param {...(string | [string, string])} arrayOfTablesAndColumns
   * @returns {this}
   */
  groupBy(...arrayOfTablesAndColumns) {
    const arrayOfTablesAndColumnsWithLowercaseColumns = /** @type {Array<string | [string, string]>} */ ([])

    for (const tableAndColumn of arrayOfTablesAndColumns) {
      if (Array.isArray(tableAndColumn)) {
        arrayOfTablesAndColumnsWithLowercaseColumns.push([tableAndColumn[0], tableAndColumn[1].toLowerCase()])
      } else {
        arrayOfTablesAndColumnsWithLowercaseColumns.push(tableAndColumn.toLowerCase())
      }
    }

    const currentGroupBy = this.queryArgs.groupBy || []
    const newGroupBy = currentGroupBy.concat(arrayOfTablesAndColumnsWithLowercaseColumns)

    return this._merge({
      groupBy: newGroupBy
    })
  }

  /** @returns {Promise<ModelOf<MC> | Array<ModelOf<MC>> | null>} */
  async ensureLoaded() {
    if (!this.isLoaded()) {
      const models = await this.toArray()

      this.set(models)
    }

    return this.loaded()
  }

  /** @returns {boolean} */
  isLoaded() {
    const {model, reflectionName} = this.args

    if (reflectionName in model.relationshipsCache) {
      return true
    } else if (reflectionName in model.relationships) {
      return true
    }

    return false
  }

  /**
   * @param {number} amount
   * @returns {this}
   */
  limit(amount) {
    return this._merge({limit: amount})
  }

  /** @returns {Array<ModelOf<MC>>} */
  preloaded() {
    if (!(this.args.reflectionName in this.args.model.relationshipsCache)) {
      throw new Error(`${this.args.reflectionName} hasnt been loaded yet`)
    }

    return /** @type {Array<ModelOf<MC>>} */ (this.args.model.relationshipsCache[this.args.reflectionName])
  }

  /** @returns {ModelOf<MC> | Array<ModelOf<MC>>} */
  loaded() {
    const {model, reflectionName} = this.args

    if (reflectionName in model.relationships) {
      return /** @type {ModelOf<MC> | Array<ModelOf<MC>>} */ (model.relationships[reflectionName])
    } else if (reflectionName in model.relationshipsCache) {
      return /** @type {ModelOf<MC> | Array<ModelOf<MC>>} */ (model.relationshipsCache[reflectionName])
    } else if (model.isNewRecord()) {
      const reflectionNameUnderscore = inflection.underscore(reflectionName)

      // Initialize as empty and try again to return the empty result
      this.set([])

      return digg(model.relationships, reflectionNameUnderscore)
    } else {
      const relationshipsLoaded = uniqunize(Object.keys(model.relationships).concat(Object.keys(model.relationshipsCache)))

      throw new Error(`${reflectionName} hasn't been loaded yet on ${model.modelClassData().name}. Loaded was: ${relationshipsLoaded.join(", ")}`)
    }
  }

  /** @returns {Array<ModelOf<MC>>} */
  loadedArray() {
    const loaded = this.loaded()

    if (Array.isArray(loaded)) {
      return loaded
    } else {
      throw new Error("'loaded' wasn't an array")
    }
  }

  // Replaces the relationships with the given new collection.
  /**
   * @param {Array<ModelOf<MC>>} newCollection
   * @returns {void}
   */
  set(newCollection) {
    this.args.model.relationships[this.args.reflectionName] = newCollection
  }

  // Pushes another model onto the given collection.
  /**
   * @param {ModelOf<MC>} newModel
   * @returns {void}
   */
  push(newModel) {
    const {model, reflectionName} = this.args

    if (!(reflectionName in model.relationships)) {
      model.relationships[reflectionName] = []
    }

    const relationshipModels = /** @type {Array<ModelOf<MC>>} */ (model.relationships[reflectionName])

    if (!relationshipModels.includes(newModel)) {
      relationshipModels.push(newModel)
    }
  }

  // Array shortcuts
  /**
   * @param {function(import("./base-model.js").default): boolean} callback
   * @returns {import("./base-model.js").default}
   */
  find(callback) { return this.loadedArray().find(callback) }

  /**
   * @param {function(import("./base-model.js").default): void} callback
   * @returns {void}
   */
  forEach(callback) { return this.loadedArray().forEach(callback) }

  /**
   * @param {function(import("./base-model.js").default): void} callback
   * @returns {Array<unknown>}
   */
  map(callback) { return this.loadedArray().map(callback) }

  /**
   * @param {PreloadValue} preloadValue
   * @returns {this}
   */
  preload(preloadValue) {
    return this._merge({preload: preloadValue})
  }

  /**
   * @param {number} page
   * @returns {this}
   */
  page(page) {
    const pageToUse = page || 1

    return this._merge({page: pageToUse})
  }

  /**
   * @param {string} pageKey
   * @returns {this}
   */
  pageKey(pageKey) {
    return this._merge({pageKey})
  }

  /** @returns {boolean} */
  isFiltered() {
    const {queryArgs} = this

    if (
      queryArgs.accessibleBy ||
      queryArgs.count ||
      queryArgs.limit ||
      queryArgs.page ||
      queryArgs.params ||
      queryArgs.per ||
      queryArgs.ransack ||
      queryArgs.search
    ) {
      return true
    }

    return false
  }

  /** @returns {QueryParamValueMap} */
  params() {
    let params = /** @type {QueryParamValueMap} */ ({})

    if (this.queryArgs.params) params = incorporate(params, this.queryArgs.params)
    if (this.queryArgs.abilities) params.abilities = this.queryArgs.abilities
    if (this.queryArgs.accessibleBy) params.accessible_by = inflection.underscore(this.queryArgs.accessibleBy)
    if (this.queryArgs.count) params.count = this.queryArgs.count
    if (this.queryArgs.distinct) params.distinct = this.queryArgs.distinct
    if (this.queryArgs.groupBy) params.group_by = this.queryArgs.groupBy
    if (this.queryArgs.ransack) params.q = this.queryArgs.ransack
    if (this.queryArgs.limit) params.limit = this.queryArgs.limit
    if (this.queryArgs.preload) params.preload = this.queryArgs.preload
    if (this.queryArgs.page) params.page = this.queryArgs.page
    if (this.queryArgs.per) params.per = this.queryArgs.per
    if (this.queryArgs.search) params.search = this.queryArgs.search
    if (this.queryArgs.select) params.select = this.queryArgs.select
    if (this.queryArgs.selectColumns) params.select_columns = this.queryArgs.selectColumns

    return params
  }

  /**
   * @param {number} per
   * @returns {this}
   */
  per(per) {
    return this._merge({per})
  }

  /**
   * @param {string} perKey
   * @returns {this}
   */
  perKey(perKey) {
    return this._merge({perKey})
  }

  /**
   * @param {CollectionRansackParams} params
   * @returns {this}
   */
  ransack(params) {
    if (params) this._merge({ransack: params})
    return this
  }

  /** @returns {Promise<Result>} */
  async result() {
    const response = /** @type {CollectionResponse<MC>} */ (await this._response())
    const models = digg(response, "collection")

    this._addQueryToModels(models)

    const result = new Result({collection: this, models, response})

    return result
  }

  /**
   * @param {CollectionSearchParams} params
   * @returns {this}
   */
  search(params) {
    if (params) this._merge({search: params})
    return this
  }

  /**
   * @param {string} searchKey
   * @returns {this}
   */
  searchKey(searchKey) {
    return this._merge({searchKey})
  }

  /**
   * @param {Record<string, string[]>} originalSelect
   * @returns {this}
   */
  select(originalSelect) {
    const newSelect = /** @type {Record<string, string[]>} */ ({})

    for (const originalModelName in originalSelect) {
      const newModelName = inflection.underscore(originalModelName)
      const newValues = []
      const originalValues = originalSelect[originalModelName]

      for (const originalAttributeName of originalValues) {
        const newAttributeName = inflection.underscore(originalAttributeName)
        newValues.push(newAttributeName)
      }

      newSelect[newModelName] = newValues
    }

    return this._merge({select: newSelect})
  }

  /**
   * @param {Record<string, string[]>} originalSelect
   * @returns {this}
   */
  selectColumns(originalSelect) {
    const newSelect = /** @type {Record<string, string[]>} */ ({})

    for (const originalModelName in originalSelect) {
      const newModelName = inflection.underscore(inflection.underscore(originalModelName))
      const newValues = []
      const originalValues = originalSelect[originalModelName]

      for (const originalAttributeName of originalValues) {
        const newAttributeName = inflection.underscore(originalAttributeName)
        newValues.push(newAttributeName)
      }

      newSelect[newModelName] = newValues
    }

    return this._merge({selectColumns: newSelect})
  }

  /**
   * @param {string} sortBy
   * @returns {this}
   */
  sort(sortBy) {
    return this._merge({ransack: {s: sortBy}})
  }

  /** @returns {Promise<Array<ModelOf<MC>>>} */
  async toArray() {
    const response = await this._response()
    const models = digg(response, "collection")

    this._addQueryToModels(models)

    return models
  }

  /** @returns {MC} */
  modelClass() {
    if (!this.args.modelClass) {
      throw new Error("No model class given in args")
    }

    return this.args.modelClass
  }

  /** @returns {ApiMakerCollection} */
  clone() {
    const clonedQueryArgs = cloneDeep(this.queryArgs)

    return new ApiMakerCollection(this.args, clonedQueryArgs)
  }

  // This is needed when reloading a version of the model with the same selected attributes and preloads
  /**
   * @param {Array<ModelOf<MC>>} models
   * @returns {void}
   */
  _addQueryToModels(models) {
    for (const model of models) {
      model.collection = this
    }
  }

  /**
   * @param {QueryArgsType} newQueryArgs
   * @returns {this}
   */
  _merge(newQueryArgs) {
    incorporate(this.queryArgs, newQueryArgs)

    return this
  }

  /** @returns {import("./command-execution.js").default} */
  _response() {
    if (!this.args) throw new Error("No args?")
    if (!this.args.modelClass) throw new Error("No modelClass in args")
    if (!this.args.modelClass.modelClassData) throw new Error(`No modelClassData on modelClass ${this.args.modelClass?.name} (${typeof this.args.modelClass})`)

    const modelClassData = this.args.modelClass.modelClassData()

    return CommandsPool.addCommand(
      {
        args: this.params(),
        command: `${modelClassData.collectionName}-index`,
        collectionName: modelClassData.collectionName,
        type: "index"
      },
      {}
    )
  }
}
